Kind: patch

- `flow.sh start`'s usage says `--ticket` takes the ticket note's path: `--ticket <note's path> --context <spec's path>`. It says so in the AGENTS.md block, the process doc, the README, the flow page, and the commands' usage and next-step lines. A start whose `--ticket` has no note at its path is refused with `--ticket needs a note's path: no note is at <path>`. A `--context` with no file at its path, in `flow.sh` or `review.sh`, is refused with `--context needs a file's path: no file is at <path>`. A note given by its name thus shows the path it was read as.
- Migration: none.

## History

- **2026-11-08**: `flow.sh start`'s usage says that `--ticket` and `--context` take the notes' paths, and its refusals say they need one. This followed a start, right after a compaction, that passed the notes' names, the way the skills' wikilinks name them. The developer chose saying "path" ("Ready: say path") over having the start also find a bare name in the vault's `issues/` and `specs/`.
