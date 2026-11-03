# Changelog

Versions a project pins by tag. A stricter gate is a minor bump; a change to the config or the `.dev/` layout a major one, with a `dev migrate` step.

## Unreleased

- The flow extracted from Tepuy's `Scripts/Tool` as two products, `DevFlow` (the engine) and `DevFlowApple` (the Apple platform commands), merged with the variants the five copies carried (`--mac`, a package at the repository root, no Watch), reading the project's values from `.dev/config.json`, with the task's state in `.dev/tasks/` and a PR's review material in `.dev/review/`. No behavior changed.
