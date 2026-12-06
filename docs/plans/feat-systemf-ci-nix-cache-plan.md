# Plan: systemf CI and the `dsh` CLI in the systemf Nix cache

## Goal
`systemfsoftware/deepseek-harness` is a public fork of `deepseek-ai/deepseek-harness` (default branch `master`). Add two things, and nothing else:
1. A lightweight CI check that builds the `dsh` CLI with Nix.
2. A workflow that pushes the built `dsh` closure to the public binary cache `https://nix.systemfsoftware.com` on every push to `master`.

When this is done, `nix run github:systemfsoftware/deepseek-harness#dsh -- --version` works and substitutes from the cache.

Rules for this change:
- Add new files only. Change no upstream file, so merges from upstream never conflict. This plan file is the one exception, and the PR may delete it.
- The repository is public. Files, commits and PR text name only public things: public repositories, the cache URL and its public key.

## Facts
- **CLI package.** `apps/cli` (`@deepseek-ai/dsh`) has bin `lib/bin.js`. Its output is unbundled ESM, and its 98 dependencies (95 of them `workspace:`) resolve from `node_modules` at runtime.
- **Build.** `pnpm run build:artifacts` runs `tsx scripts/build.ts --scope artifacts`: the native gate, `tsc-compat` for the host and client faces, tsdown, and the Web build.
- **Toolchain pins.** `packageManager` is `pnpm@11.28.5`. `engines.node` is `^24.22.3 || >=26.13.1`.
- **Native code.** `native/system` compiles C with `cc` and `musl-gcc` (`native/system/scripts/build.ts`) into `bin/landlock-run` (static musl) and `bin/{glibc,musl}/system.node`. No prebuilt binaries are committed. Session persistence needs the flock addon.
- **Install scripts and system binaries.** `koffi` and `node-pty` are allowed builds (`pnpm-workspace.yaml` `allowBuilds`). `node:sqlite` is built into Node. The local sandbox probes for `bwrap` on `PATH`.
- **Flake input.** The flake input `github:systemfsoftware/systemfsoftware/15b4d2ab1e2af0a154fad2b9af7bd1f6449b3606` (follow its `nixpkgs`) provides:
  - `pnpm_11` 11.27.0, `nodejs_26` 26.13.0, `nodejs_24` 24.21.0 and `bubblewrap` 0.12.0.
  - `fetchPnpmDeps` and `musl`.
- **Cache.** The URL is `https://nix.systemfsoftware.com` and the public key is `nix-cache-1:wXA8I4DayNW9q6enUyQA/P/nT38pGSTLt374t3gsn7M=`.
- **Push workflow to copy.** [`systemfsoftware/comment-checker` `.github/workflows/nix-cache-push.yml`](https://github.com/systemfsoftware/comment-checker/blob/master/.github/workflows/nix-cache-push.yml) is the template.
- **Mergify config to copy.** Model `.mergify.yml` on `systemfsoftware/comment-checker` `.mergify.yml`: `extends: .github`, with merge condition `check-success = check`.

## Units

### 1. `flake.nix` and `flake.lock`
- Add the `core` input above, with `nixpkgs.follows = "core/nixpkgs"`.
- Set `nixConfig` to the cache URL and public key.
- Systems: `x86_64-linux` and `aarch64-linux`.
- Outputs, each pointing to the derivation from `nix/dsh.nix`:
  - `packages.<system>.dsh` and `packages.<system>.default`.
  - `apps.<system>.default`.
  - `checks.<system>.dsh`.

Verification: `nix flake check` passes.

### 2. `nix/dsh.nix`: the runnable CLI
- **Node.** Use a Node that meets `engines.node`. If no pinned nixpkgs carries 26.13.1 or later, build `nodejs_26.overrideAttrs` at 26.13.1. Do not lower the engines floor.
- **pnpm.**
  - Use `pnpm_11`, with `npm_config_manage_package_manager_versions=false` so pnpm downloads nothing inside the sandbox.
  - If pnpm 11.27 cannot read the lockfile, override it to 11.28.5.
- **Dependencies.** Get them from `fetchPnpmDeps` (fixed-output hash) for the whole workspace. Install offline with `--ignore-scripts`, then `pnpm rebuild node-pty koffi`.
- **Build.** Put `musl`, a C compiler, `python3`, `nodejs` and `pnpm` in `nativeBuildInputs`, then run `pnpm run build:artifacts`.
  - If the Web or client steps cannot run offline, build only what the CLI needs: the native gate, then `build:lib:host`.
  - Record the fallback in the PR body.
- **Install.**
  - Run `pnpm --filter @deepseek-ai/dsh deploy --prod --offline "$out/lib/dsh"`. Add `--legacy` or `inject-workspace-packages`, whichever pnpm 11 needs.
  - Check that the deployed tree contains the native addon binaries for the platform.
  - Wrap the bin: `makeWrapper ${nodejs}/bin/node $out/bin/dsh --add-flags $out/lib/dsh/lib/bin.js --prefix PATH : ${bubblewrap}/bin`.
  - Set `meta.mainProgram = "dsh"`.
- **Install check.**
  - `dsh --version` prints the version from `apps/cli/package.json`.
  - A second command must load session persistence, so that the flock addon is exercised.

Verification:
- `nix build .#dsh -L` succeeds on x86_64-linux.
- `./result/bin/dsh --version` prints that version.
- With `DEEPSEEK_API_KEY` set, `./result/bin/dsh --profile headless "say hi"` completes one turn.

### 3. `.github/workflows/systemf-check.yml`
- Trigger it on `push` to `mergify/merge-queue/**` and on `workflow_dispatch`. Add no `pull_request` trigger and no push to `master`.
- One job, named `check`, on `ubuntu-latest`. Its steps:
  - `DeterminateSystems/nix-installer-action`, at the same pinned SHA as the template, with the cache as an extra substituter and trusted key.
  - `nix build .#dsh -L`.
  - `./result/bin/dsh --version`.

Verification: a `workflow_dispatch` run on the PR branch is green.

### 4. `.github/workflows/systemf-nix-cache-push.yml`
- Copy the template workflow with these changes:
  - Branch `master`.
  - `EXTRA_OUTPUTS: dsh`.
  - Delete the `workspace-tarballs.members` evaluation and the devShell build. This repository publishes no package tarballs to the cache.
- Keep these steps:
  - The secret-presence check.
  - The signing-key self-check.
  - The `nix copy` to the S3 store, with zstd and multipart.
  - The check that the cache serves every pushed narinfo with a `nix-cache-1` signature.
  - The key removal.
  - The wall-time summary.
- The job reads the `nix-cache-push` environment.

Verification: after merge, both architectures go green, and the summary says every pushed path is served with a `nix-cache-1` signature.

### 5. `.mergify.yml`
- A `default` queue rule with `check-success = check`, as in the template.
- An `upstream-sync` queue rule with `merge_method: merge`, for PRs whose head branch matches `^sync/upstream`. Merges from `deepseek-ai/deepseek-harness` keep their history.

### 6. `nix/README.md`
Add a README that covers:
- How to use it: `nix run github:systemfsoftware/deepseek-harness#dsh` and `nix profile install github:systemfsoftware/deepseek-harness#dsh`.
- The substituter and key lines.
- Which workflows this fork owns: `systemf-check` and `systemf-nix-cache-push`. Every upstream workflow is disabled in the repository settings, including those that arrive with an upstream merge.

## Done when
1. `nix build .#dsh -L` and `./result/bin/dsh --version` succeed locally.
2. `nix flake check` passes.
3. `systemf-check` is green on the PR branch through `workflow_dispatch`.
4. The PR is open.
