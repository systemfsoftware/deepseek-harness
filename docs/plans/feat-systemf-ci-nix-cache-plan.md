---
title: "feat: systemf CI and the dsh CLI in the systemf Nix cache"
type: feat
date: 2026-12-06
artifact_contract: ce-unified-plan/v1
product_contract_source: ce-plan-bootstrap
execution: code
---

# feat: systemf CI and the dsh CLI in the systemf Nix cache

## Goal Capsule

- **Objective:** anyone can run the fork's `dsh` CLI with `nix run github:systemfsoftware/deepseek-harness#dsh` and receive it prebuilt from the public cache `https://nix.systemfsoftware.com`, and every change to the fork's `master` is built by a lightweight check before it merges.
- **Means:** a root flake that builds a runnable `dsh`, one merge-queue check workflow, one cache-push workflow copied from `systemfsoftware/comment-checker`, and a Mergify config. New files only.
- **Authority:** the user's request ("lightweight CI and publishing the cli to our public nix cache, i don't care about the other stuff") outranks this plan; this plan outranks the executor's preferences.
- **Stop conditions:** stop and report if `dsh` cannot be built offline in the Nix sandbox without editing an upstream file, or if the cache-push contract (signing key, R2 store) cannot be met by the copied workflow.
- **Execution profile:** one PR. Packaging and CI config; prove it with builds and smoke runs, not unit tests.
- **Finish and ship:** the executor builds and verifies locally, opens the PR, and leaves merging to the owner.

---

## Product Contract

### Problem Frame

`systemfsoftware/deepseek-harness` is a public fork of `deepseek-ai/deepseek-harness` (default branch `master`). It has no systemf CI, no merge queue and no way to install `dsh` except building the pnpm monorepo by hand. Consumers inside systemf, such as an agent runner that launches `dsh --profile acp`, need a pinned, prebuilt `dsh` on PATH.

### Requirements

- R1. `nix build github:systemfsoftware/deepseek-harness#dsh` produces a `bin/dsh` that runs offline for commands that need no model: `--version`, and profile composition with `--dump-config`.
- R2. The built `dsh` loads its native `flock` addon, which session persistence needs.
- R3. Every push to `master` pushes the `dsh` closure for x86_64-linux and aarch64-linux to the public cache, signed with the `nix-cache-1` key, and the workflow fails if the cache does not serve every pushed path with that signature.
- R4. A check named `check` builds `.#dsh` on Mergify merge-queue drafts and on manual dispatch, and on nothing else.
- R5. Mergify queues fork PRs on `check` with squash, and queues upstream-sync PRs with a merge commit.
- R6. No upstream file changes, so upstream merges never conflict on this work.
- R7. The repository is public: files and PR text name only public things.

### Scope Boundaries

- Not running upstream's test, lint, typecheck or e2e suites (user-excluded).
- Not shipping the Web UI (`dsh web`, `apps/web/dist`) or the desktop app in the Nix package. The `headless`, `tui`, `sdk` and `acp` profiles do not read `apps/web/dist`.
- Not changing `dsh`'s `engines.node` floor.
- Considered and not built: a custom check that compares the deployed tree against `pnpm pack` output. The install check's `--dump-config` run loads every bundle's plugins, which fails loudly when a deployed package lacks a file. Evidence that would change this: a missing non-JS asset that only surfaces at model-turn time.
- Considered and not built: a per-workflow `if: github.repository == ...` guard on upstream workflows. It edits upstream files (R6).

#### Deferred to Follow-Up Work

- A repository ruleset on `master` mirroring `systemfsoftware/comment-checker` (PR required, one approval, no force-push), and confirming the org Mergify app covers this repository.
- Disabling upstream's 38 workflows once Actions registers them, and again for any new workflow an upstream sync brings in.
- Building the Web UI into the package if a consumer needs `dsh web` from Nix.
- Bumping the shared `systemfsoftware/systemfsoftware` nixpkgs pin, which other repositories follow.

---

## Planning Contract

### Key Technical Decisions

- KTD1. **Pin `nixos-unstable` directly; do not follow the shared base flake's nixpkgs.** The base flake pins nixpkgs from 2026-09-29, where `nodejs_26` is 26.13.0 and `nodejs_24` is 24.21.0, both below the engines floor. Current `nixos-unstable` has `nodejs_26` 26.14.0 and `nodejs_24` 24.22.3, prebuilt in the NixOS cache. This satisfies settled decision 5 (keep the floor, build a Node that meets it) without a from-source Node build of 15 to 90 minutes per architecture. Use `nodejs_26`.
- KTD2. **Build only what the CLI loads: the host face.** Run the native gate with `--host-addon-only`, then `scripts/compile-referenced-projects.ts host-libraries` (typert, host `tsc -b`, host `tsdown`, which bundles `apps/cli/lib/bin.js`). Skip the desktop, client and `vite` steps of `build:artifacts`. They serve only `dsh web` and the desktop app (Scope Boundaries) and are the steps with unchecked network use.
- KTD3. **Supply the build's git read through `DSH_CLIENT_COMMIT_HASH`.** `scripts/client-build-environment.ts` runs `git rev-parse HEAD` unless the variable is set, and the Nix source has no `.git`. Set it from the flake's `self.rev`, falling back to a fixed all-zero hex value for a dirty tree, because the script validates hex.
- KTD4. **Dependencies come from nixpkgs `fetchPnpmDeps` with `fetcherVersion = 5` and `pnpmConfigHook`.** The hook installs offline with `--ignore-scripts`. Rebuild the allowed install-script packages the runtime needs (`node-pty`, `koffi`, `esbuild`) afterwards, with Node headers from the Nix Node and `npm_config_build_from_source` so nothing is downloaded. Set `npm_config_manage_package_manager_versions=false` so the `pnpm@11.28.5` pin does not trigger a download from nixpkgs' pnpm 11.27.0; override pnpm to 11.28.5 only if 11.27.0 rejects the lockfile.
- KTD5. **Install with `pnpm deploy --legacy --prod --config.node-linker=hoisted`,** the recipe upstream already runs in `scripts/build-exe-for-ssh-helper.ts`, then wrap `lib/bin.js` with `makeWrapper` around the Nix Node, with `bubblewrap` on PATH. If deploy cannot run offline from the prefetched store, copy the built workspace's production closure instead and record which path was taken in the PR body.
- KTD6. **Prove the addon in `installCheckPhase`** with the same Node the wrapper uses: `dsh --version`, `dsh --profile headless --dump-config` under a temporary `DSH_HOME`, and a direct Node probe that imports `@deepseek-ai/node-addon-system`'s flock entry from the deployed tree and takes and releases an exclusive lock on a temporary file.
- KTD7. **Copy the cache-push workflow, do not redesign it** (settled decision 3). Change only the branch, the outputs list (`dsh`) and remove the package-tarball and devShell steps this repository does not have.
- KTD8. **The check runs only on queue drafts and `workflow_dispatch`** (settled decision 4). Before the workflow file reaches `master`, GitHub cannot dispatch it, so this PR's own proof is the local build; the first dispatch run happens after merge.

### High-Level Technical Design

```mermaid
flowchart LR
  PR[fork PR] --> Q[Mergify queue draft]
  Q --> C[systemf-check: nix build .#dsh + smoke]
  C -->|green| M[master]
  M --> P[systemf-nix-cache-push x86_64 + aarch64]
  P --> R2[(R2 store, nix-cache-1 signed)]
  R2 --> S[nix.systemfsoftware.com]
  S --> U[nix run github:systemfsoftware/deepseek-harness#dsh]
```

### Risks

- The fixed-output dependency hash may differ between x86_64 and aarch64 if pnpm fetches only host-platform optional packages. Mitigation: `fetchPnpmDeps` fetches for all supported architectures; if the first aarch64 push run reports a hash mismatch, set a per-system hash.
- `native/system` compiles with `-Werror`; nixpkgs' hardening flags could add warnings. Mitigation: if they do, disable only the offending hardening flag in the derivation, not `-Werror` in upstream code (R6).
- Upstream syncs that change `pnpm-lock.yaml` change the dependency hash, so the check fails until the hash is updated. That failure is loud on the sync PR's queue draft, which is where it should surface.
- Consumers without `accept-flake-config` (or the substituter in their own Nix config) build from source silently. Mitigation: the README states the substituter and key lines.

---

## Implementation Units

### U1. Flake skeleton

**Goal:** a root flake that exposes `dsh` for both Linux architectures and advertises the cache.

**Requirements:** R1, R6, R7

**Dependencies:** none

**Files:**
- `flake.nix`
- `flake.lock`

**Approach:**
1. Input `nixpkgs` at `github:NixOS/nixpkgs/nixos-unstable`, locked (KTD1).
2. `nixConfig` with `extra-substituters = https://nix.systemfsoftware.com` and `extra-trusted-public-keys` set to the `nix-cache-1` public key.
3. For `x86_64-linux` and `aarch64-linux`: `packages.dsh`, `packages.default`, `apps.default`, and `checks.dsh`, all from `nix/dsh.nix`.
4. Pass `self.rev or null` into the package for KTD3.

**Test expectation:** none -- configuration; U2's build and `nix flake check` prove it.

**Verification:** `nix flake check` evaluates both systems without error.

### U2. The `dsh` derivation

**Goal:** a runnable, offline-built `dsh` whose install check proves the CLI and its native addon load.

**Requirements:** R1, R2, R6

**Dependencies:** U1

**Files:**
- `nix/dsh.nix`

**Approach:**
1. Source is the whole repository (the workspace has about 470 manifests and `vendor/` link overrides), filtered to drop `.git` and build outputs.
2. Toolchain per KTD1 and KTD4: `nodejs_26`, `pnpm_11`, `pnpmConfigHook`, `python3`, a C compiler, `makeWrapper`.
3. Dependencies per KTD4, then rebuild `node-pty`, `koffi` and `esbuild`.
4. Build per KTD2 with `DSH_CLIENT_COMMIT_HASH` per KTD3.
5. Install per KTD5 into `$out/lib/dsh`; wrap `$out/bin/dsh`; set `meta.mainProgram = "dsh"`.
6. Install check per KTD6, with `doInstallCheck = true`.

**Execution note:** packaging work; iterate on `nix build -L` and read the log. Check the `-Werror` and offline-network risks first, by building the native gate before the TypeScript steps.

**Patterns to follow:** `scripts/build-exe-for-ssh-helper.ts` (deploy flags and native payload checks); `native/system/packages/linux-x64/prebuilds.json` (addon layout `bin/glibc/system.node`).

**Test scenarios:**
- `dsh --version` exits 0 and prints the version in `apps/cli/package.json`.
- `DSH_HOME=<tmp> dsh --profile headless --dump-config` exits 0 with no network and no API key, which loads every headless bundle's plugins from the deployed tree.
- A Node probe in the output tree imports the flock entry of `@deepseek-ai/node-addon-system`, locks a temp file exclusively, and unlocks it.
- The deployed tree contains `node_modules/@deepseek-ai/node-addon-system-linux-<arch>/bin/glibc/system.node`.

**Verification:** `nix build .#dsh -L` succeeds on x86_64-linux with the install check enabled; `./result/bin/dsh --version` prints the version.

### U3. Merge-queue check workflow

**Goal:** the `check` job Mergify gates on.

**Requirements:** R4

**Dependencies:** U2

**Files:**
- `.github/workflows/systemf-check.yml`

**Approach:**
1. Triggers: `push` to `mergify/merge-queue/**` and `workflow_dispatch` only (KTD8).
2. One job `check` on `ubuntu-latest`: the Nix installer action at the SHA comment-checker pins, with the systemf cache as an extra substituter, then `nix build .#dsh -L` (which runs the install check).
3. `permissions: contents: read`; `concurrency` per ref.

**Test expectation:** none -- CI config; proved by its first run after merge.

**Verification:** `actionlint` reports nothing for the file.

### U4. Cache-push workflow

**Goal:** `dsh` closures for both architectures land in the public cache, signed and verified.

**Requirements:** R3, R7

**Dependencies:** U2

**Files:**
- `.github/workflows/systemf-nix-cache-push.yml`

**Approach:** copy `systemfsoftware/comment-checker`'s `.github/workflows/nix-cache-push.yml` (KTD7). Keep the secret-presence check, the signing-key self-check against the public key, the `nix copy` to the R2 S3 store with zstd and multipart upload, the served-narinfo signature check, key removal and the wall-time summary. Change the branch to `master` and the outputs to `dsh`; remove the tarball and devShell steps. The job uses environment `nix-cache-push`.

**Patterns to follow:** the comment-checker workflow, step for step.

**Test expectation:** none -- CI config; proved by its first run after merge.

**Verification:** `actionlint` reports nothing; a diff against the template shows only the listed changes.

### U5. Mergify config

**Goal:** the queue that gates fork PRs on `check` and keeps upstream-sync history.

**Requirements:** R5

**Dependencies:** U3

**Files:**
- `.mergify.yml`

**Approach:**
1. `extends: .github` as every systemf repository does.
2. Queue `default`: merge condition `check-success = check`, squash.
3. Queue `upstream-sync`: same condition, `merge_method: merge`, for head branches matching `^sync/upstream`.

**Test expectation:** none -- configuration; Mergify validates it on the PR.

**Verification:** Mergify's config check on the PR reports the file valid.

### U6. README for the Nix package

**Goal:** a user and a maintainer can find how to install `dsh` from the cache and which workflows are the fork's own.

**Requirements:** R7

**Dependencies:** U1, U3, U4

**Files:**
- `nix/README.md`

**Approach:** short sections: install (`nix run` and `nix profile install`), the substituter and key lines for users who do not accept flake config, what the package excludes (Web UI, desktop), and the fork-owned workflows (`systemf-check`, `systemf-nix-cache-push`) with the note that upstream workflows are disabled in repository settings.

**Test expectation:** none -- documentation.

**Verification:** every command and URL in it matches the flake and workflows.

---

## Verification Contract

- Local: `nix build .#dsh -L` on x86_64-linux passes with the install check (U2 scenarios).
- Local: `nix flake check` passes.
- Local: `actionlint` passes on both workflow files.
- After merge (owner-side, outside this PR): a `workflow_dispatch` run of `systemf-check` is green, and the first `systemf-nix-cache-push` run is green on both architectures with every pushed path served and signed.

## Definition of Done

- The six units are committed on `feat/systemf-ci-nix-cache` with no upstream file changed.
- The local verification above passes, with raw output cited in the PR body.
- The PR is open against `systemfsoftware/deepseek-harness` `master`, with the deferred follow-ups listed.

## Sources

- Repository: `scripts/build.ts`, `scripts/compile-referenced-projects.ts`, `scripts/client-build-environment.ts`, `scripts/build-exe-for-ssh-helper.ts`, `native/system/scripts/build.ts`, `native/system/packages/entry/src/flock.ts`, `pnpm-workspace.yaml`, `apps/cli/package.json`.
- Template: `systemfsoftware/comment-checker` `.github/workflows/nix-cache-push.yml` and `.mergify.yml`.
- nixpkgs `fetchPnpmDeps` / `pnpmConfigHook` (fetcherVersion 5); `nixos-unstable` versions read with `nix eval` on 2026-12-06.
