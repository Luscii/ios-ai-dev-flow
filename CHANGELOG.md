# Changelog

Versions a project pins by tag. A stricter gate is a minor bump; a change to the config or the `.dev/` layout a major one, with a `dev migrate` step.

## Unreleased

- The Codex reviewer runs with no MCP server: its plugins off (`--disable plugins`) and each server its config files list disabled by name, verified through `codex mcp list` before the review starts. It used to disable the `xcode` server alone, which Codex refuses in a repository whose `.codex/config.toml` doesn't define it.
- `dev suites` (`./Scripts/suites.sh`) runs the bash suites in `Scripts/tests/` and the tool's Swift tests, as `check` does when anything under `Scripts/` changed; the dev-flow repository runs it as one of its checks, with `swift build` and `swift test`, through its own `.dev/config.json` and `AGENTS.md`.
- The flow extracted from Tepuy's `Scripts/Tool` as two products, `DevFlow` (the engine) and `DevFlowApple` (the Apple platform commands), merged with the variants the five copies carried (`--mac`, a package at the repository root, no Watch), reading the project's values from `.dev/config.json`, with the task's state in `.dev/tasks/` and a PR's review material in `.dev/review/`. No behavior changed.
