Kind: minor

- The block `dev install` writes in `AGENTS.md` follows the project's options: with `pr.draft` it says only the developer marks a PR ready, with `pr.noTrace` that a PR review's findings go to the developer in the chat, and in a private layer it names each command whose shim the team's own script left out by `./Scripts/dev <command>`, as the size approval `approved.sh` takes there.
- `dev doctor` fails a PR template with a `## Screenshots` or `## Follow-ups` heading while `pr.report` is `"local"`, since every publish fails on it.
- `config.sh frameworkVault`'s refusal and doctor's notes name the file they read dev-flow-work's vault from: the clone's `.dev/.env` when it has the line, `~/.config/dev-flow/settings` otherwise, and the `run-review` skill asks for the folder only when neither names one.
- `flow.sh start`'s refusal of a branch with commits of its own adds the merge of `origin`'s branch, with the ours strategy, before the candidate, so `publish.sh`'s push needs no force a ruleset may refuse.
- The block and the `opening-pr` skill say that accepting a finding's risk is for a Medium one only, and name `flow.sh --coverage targeted --reason <why>` for the recheck of a fix of a PR review's findings.
- The process doc, `Docs/options.md`, the skills and the README say what the code does where the review of the development process found them otherwise: what the start refuses, `review.sh resume`'s refusals, what `publish.sh` copies, the schema approval, shared simulators, the simulators' names and boots, the Watch's UI run, a review ticket's worktree, the steps of a branch already on `origin`, a new project's ignores and `Package.resolved`, and one list of the `.dev/.env` lines and of the suites' limits.
- Migration: run `./Scripts/dev install` after the bump, which rewrites the block, and rename a PR template's `## Screenshots` or `## Follow-ups` heading where `pr.report` is `"local"`.

