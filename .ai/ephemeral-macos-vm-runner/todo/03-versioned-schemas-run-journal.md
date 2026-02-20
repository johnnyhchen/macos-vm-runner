# 03: Versioned Schemas + Run Journal

## Goal

Define versioned on-disk schema types and durable run journaling (`run-state.json`).

## Changes (Single Commit)

- Define schema structs with `schema_version`:
  - `template.json` (template metadata)
  - `run.json` (run intent, requested services, sizing overrides)
  - `run-state.json` (durable lifecycle journal)
  - `shared/ready.json` (guest readiness)
- Implement strict decoding with clear errors for mismatched `schema_version`.
- Add an internal state machine enum for run states and transitions:
  - `created`, `booting`, `ready`, `running_job`, `stopping`, `stopped`, `failed`
- Ensure every `vmctl run` step updates `run-state.json` durably.

## Files

- `Sources/VMRunnerCore/Schema/...`
- `Sources/VMRunnerCore/RunState/...`
- `Tests/...` (JSON fixture tests)

## QA

- [ ] `swift test` (decode/encode fixtures)

