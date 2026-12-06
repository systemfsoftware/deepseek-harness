---
title: DeepSeek API-key header setting and a version-readable Nix entry - Plan
type: feat
date: 2026-12-06
topic: deepseek-api-key-header
artifact_contract: ce-unified-plan/v1
execution: code
---

# DeepSeek API-key header setting and a version-readable Nix entry - Plan

## Goal Capsule

- **Objective:** An operator can point `dsh`'s DeepSeek API-key route at a Messages-compatible gateway that accepts only `Authorization: Bearer`, and a launcher that reads `dsh`'s version from its package manifest finds it for the Nix-built `dsh`.
- **Means:** a validated `apiKeyHeader` setting on `@deepseek-ai/dsh-llm-deepseek-api-key` (KTD1), and a `bin/dsh` wrapper inside the installed CLI package that `$out/bin/dsh` links to (KTD2).
- **Authority:** this plan, then `AGENTS.md` (repository rules, no hardcoded tunables, docs accompany code), then `nix/README.md`.
- **Stop conditions:** stop if `ctx.deepseekAuth.authorize` cannot send the key as `authorization` without a change to `@deepseek-ai/dsh-deepseek-auth`'s public types; report it instead of widening the change.
- **Execution profile:** one PR. Upstream files change only in the API-key package; the Nix change is fork-owned.
- **Finishes and ships:** the implementing lane opens the PR; the merge queue's `check` job builds `.#dsh`; the cache-push workflow publishes it on merge.

## Product Contract

### Summary

The DeepSeek API-key route gains a setting that chooses how the key is presented: `x-api-key` (default, unchanged) or `authorization` (sent as `Bearer <key>`). The Nix package exposes its entry point inside the CLI package so the package manifest sits next to it.

### Requirements

- R1. With no `apiKeyHeader` set, every DeepSeek API-key request and `/models` listing sends the key exactly as today, in `x-api-key`.
- R2. With `apiKeyHeader: authorization`, the key is sent only as `Authorization: Bearer <key>` on Messages requests and listings, and never in `x-api-key`.
- R3. An unknown `apiKeyHeader` value fails at load with a message naming the setting and its allowed values.
- R4. Following the symlink `$out/bin/dsh` reaches an executable inside the installed CLI package, and the package's `package.json` (name `@deepseek-ai/dsh`) sits in a parent directory within four levels of it.

### Scope Boundaries

- No change to `@deepseek-ai/dsh-llm-deepseek` (the Messages adapter), `deepseek-auth`, or the account route.
- No environment-variable fallback for the header; it is a profile or settings value.

## Planning Contract

### Key Technical Decisions

- KTD1. **`apiKeyHeader: 'x-api-key' | 'authorization'`, default `'x-api-key'`, volatile like `apiKeyEnv`.** `ctx.deepseekAuth.authorize` already accepts `apiKeyHeaders` and formats `authorization` as `Bearer <key>` (`packages/account/deepseek-auth/src/index.ts:230`); the route hardcodes `['x-api-key']` (`packages/llm/llm-deepseek-api-key/src/index.ts:54`). Passing `[config.apiKeyHeader]` there is the whole runtime change. Governs R1–R3.
- KTD2. **Wrapper at `$out/lib/dsh/apps/cli/bin/dsh`, symlinked from `$out/bin/dsh`.** A launcher that resolves the binary's real path and looks for `package.json` in the parent directories then finds `apps/cli/package.json`. `meta.mainProgram` stays `dsh`. Governs R4.

### Sources

- `packages/llm/llm-deepseek-api-key/src/config.ts` (Config schema, `apiKeyEnv` pattern), `src/index.ts:47-62` (`resolveAuth`), `tests/config.spec.ts`.
- `packages/account/deepseek-auth/src/index.ts:215-233` (header formatting).
- `nix/dsh.nix` (`installPhase`, `installCheckPhase`).

## Implementation Units

### PR1: API-key header setting and version-readable Nix entry

Waits on: nothing. Base: `origin/master`.

#### U1. `apiKeyHeader` setting

- **Goal:** R1–R3.
- **Files:** `packages/llm/llm-deepseek-api-key/src/config.ts`, `src/index.ts`, `tests/config.spec.ts` (and the test that covers request headers, if one exists), `README.md` plus its translated READMEs per `docs/AGENTS.md`.
- **Approach:** add the field to `Config`, `Options`, `plainOptions` and `ResolvedDeepSeekOptions`; pass `apiKeyHeaders: [connection.apiKeyHeader]` in `resolveAuth`. Document the setting in the package README's configuration section.
- **Test scenarios:** default config resolves `x-api-key`; `authorization` yields headers `{ authorization: 'Bearer <key>' }` and no `x-api-key`; a listing request uses the same header; an invalid value is rejected by the schema.
- **Verification:** `pnpm vitest run packages/llm/llm-deepseek-api-key`, `pnpm run typecheck`, `pnpm run lint`, `pnpm run doc-sync`.

#### U2. Nix entry inside the CLI package

- **Goal:** R4.
- **Files:** `nix/dsh.nix`, `nix/README.md`.
- **Approach:** in `installPhase`, `makeWrapper` to `$out/lib/dsh/apps/cli/bin/dsh` and `ln -s` it to `$out/bin/dsh`. Extend `installCheckPhase`: `realpath $out/bin/dsh` is under `$out/lib/dsh/apps/cli/`, and that package's `package.json` names `@deepseek-ai/dsh`.
- **Verification:** `nix build .#dsh -L` passes its install check (CI `check` job).

## Verification Contract

- `pnpm vitest run packages/llm/llm-deepseek-api-key`, `pnpm run typecheck`, `pnpm run lint`, `pnpm run doc-sync` pass locally (per `.agents/skills/dsh-pre-push-checks/SKILL.md`).
- `nix build .#dsh` passes, including the extended install check. When the lockfile is unchanged the `pnpmDeps` hash stays valid.
- Against a local Messages-compatible endpoint that accepts only Bearer, `dsh --profile headless` with `apiKeyHeader: authorization` and `baseURL` set completes one turn.

## Definition of Done

- R1–R4 hold, with the checks above green.
- The package README states the setting; no other docs change.
- No dead code or experimental branches remain in the diff.
