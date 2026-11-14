Kind: patch
- Migration: none, but for a project's `.dev/skills/` note that names one of these skills' sections by its old name: `run-tests`' sections that start with "If" are now its When something fails, `release-notes`' and `bump-version`'s sections are numbered steps, `sync-worktrees`' are two bullets, and `roadmap`'s After shipping work in the repo ends its Updating the roadmap.
- The other nine skills, `writing-tickets`, `roadmap`, `run-review`, `writing-spec`, `sync-worktrees`, `run-tests`, `deploy-device`, `release-notes` and `bump-version`, are about a sixth shorter, from about 10,550 tokens to 8,650, counted as characters over four: each rule AGENTS.md or the process doc owns is a pointer to it, and they carry no history.
- Each trigger phrase belongs to one skill: a merged PR is `run-review`'s alone, "what's next" is `writing-tickets`', `sync-worktrees` is for a worktree `wt.sh new` didn't make, and `bump-version` no longer takes a release's phrases.
- Every skill's description is plain YAML, which a strict loader reads, where `run-review`'s wasn't, in at most 480 characters. The twelve, which every session carries on every turn, fall from about 1,350 tokens to 860.

## History

- **2026-11-13**: every skill's description is plain YAML of at most 480 characters, each trigger phrase belongs to one skill, and the vault's and the tools' skills, like the UI path's, point to the owner of each rule they shared and carry no history, as the developer chose at the 3.7.0 audit's review of the prompts ("Take them all").
