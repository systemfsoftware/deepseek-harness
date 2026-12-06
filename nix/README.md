# dsh with Nix

This fork builds the `dsh` CLI with Nix and publishes it to the public binary cache `https://nix.systemfsoftware.com` for `x86_64-linux` and `aarch64-linux`.

## Install

```sh
nix run github:systemfsoftware/deepseek-harness#dsh -- --version
nix profile install github:systemfsoftware/deepseek-harness#dsh
```

The flake's `nixConfig` names the cache. Nix uses it only when you accept the flake's config (`--accept-flake-config`, or `accept-flake-config = true`). Otherwise add the cache to your own Nix configuration, or Nix builds `dsh` from source:

```
extra-substituters = https://nix.systemfsoftware.com
extra-trusted-public-keys = nix-cache-1:wXA8I4DayNW9q6enUyQA/P/nT38pGSTLt374t3gsn7M=
```

## What the package contains

The package builds the Host face only: the CLI and the profiles that do not serve the Web UI (`headless`, `tui`, `sdk`, `acp`). It does not include the Web UI (`dsh web`) or the desktop app.

The build runs `dsh --version`, composes the `headless` profile with `--dump-config`, and loads the native `flock` addon before the package is accepted.

## Updating after an upstream sync

A change to `pnpm-lock.yaml` changes the hash of `pnpmDeps` in `nix/dsh.nix`. Set `hash = lib.fakeHash;`, run `nix build .#dsh.pnpmDeps`, and copy the hash Nix reports.

## Workflows this fork owns

- `systemf-check` runs on Mergify merge-queue drafts and on manual dispatch. Its `check` job gates merges.
- `systemf-nix-cache-push` runs on every push to `master` and pushes the signed `dsh` closure to the cache.

Upstream's workflows are disabled in the repository settings, including any that arrive with an upstream sync.
