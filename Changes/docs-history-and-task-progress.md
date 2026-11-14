Kind: patch
- Migration: none. A project's `Docs/development-process.md` links to the framework's, so the bump brings the rewritten doc.
- The process doc's History, a third of every full read of it, moves to `Docs/development-history.md`, which only dev-flow's own checkout keeps and the doc names. `changes.sh release` writes a release's History entries there, so they no longer add counted lines to the release's PR.
- The doc's Task progress is grouped by stage, under The task, The stages, The reviews and their findings, The PR and the merge, and The flow, with the start's refusals in one place. It keeps every refusal, escape, exit code and command form, and leaves the mechanics, the output's details and the dated reasons to the code, `--help` and the History.
- Parallel agents has subsections, Model and effort, Worktrees, Xcode and Simulators, with a table of the checkout's simulators and numbered steps for adopting a branch that has commits.
- The doc falls from about 39,400 tokens to 22,700, counted as characters over four: Task progress from about 11,800 to 7,600, and Parallel agents from 2,800 to 2,200.
- `test-skills.sh` checks that every section, phrase and anchor of the doc that dev-flow's code, its messages, the README, the templates and the skills cite is in it, wherever a comment or a message wraps it.

## History

- **2026-11-13**: the process doc's History becomes a file of its own, which only dev-flow keeps, and its Task progress keeps every refusal, escape, exit code and command form while leaving the mechanics, the output's details and the dated reasons to the code, `--help` and the History, as the developer chose at the 3.7.0 audit's review of the prompts ("Take them all"). The History was about 12,000 of the doc's 36,700 tokens, read in full with the rules.
