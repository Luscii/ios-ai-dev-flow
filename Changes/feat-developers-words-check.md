Kind: minor

- The agents' hook checks each `--reason` that records the developer's words against the session's transcript, Claude Code's and Codex 0.165.0's: `approved.sh`'s, with the value its size step gives `PR_SIZE_OVERRIDE`, and `task.sh`'s `answer`, `decide`, `back --by developer` and `stage <id> skipped`.
  - The whole reason must be in what the developer typed or answered in the current turn, at word boundaries, ignoring case, runs of whitespace and the kind of quote marks. A paraphrase is denied, and the denial says to ask them or to quote their words exactly.
  - In Claude Code, the turn is their last typed message, one typed while the agent works included, without its pastes, and their answers to `AskUserQuestion` after it: the options picked, the text typed and the notes.
  - In Codex, it's the messages they typed in the hook's turn, the answers in a reply to a question, and Plan mode's chosen labels and notes. A paste counts there, since Codex's transcript doesn't mark one.
  - The hook also denies a call whose words a variable or a command substitution holds, every `task.sh`, `approved.sh` and `dev` call that `xargs` runs, a subagent's call, and a call whose transcript it can't read, each naming why.
  - `task.sh approve` and `task.sh switch` aren't checked.
- The checked commands' usage and refusals name `--reason <the developer's words>`, in place of `<what the developer decided>`, `<what the developer answered>` and `<what the developer asked>`.
- Migration: none. Record a decision with the developer's words as they gave them in the turn: an option's label, a part of their message, or a note.

## History

- **2026-11-16**: the developer decided the check of their words in a grilling of ten questions. A reason found in none of their messages or answers is refused. The match is the whole reason, verbatim. Every command that records their words is checked but `task.sh approve` and `task.sh switch`. The window is the current turn. A transcript the hook can't read denies the call. The transcript isn't guarded against writes. Pastes don't count. There's no escape. Claude Code's and Codex's checks land in one release. A subagent's call is denied.
- **2026-11-16**: asked by the design's review, the developer decided that the match sits at word boundaries ("Word boundaries (Recommended)"), and that a paste counts in Codex, whose rollout can't tell one from typed text ("Accept it in Codex (Recommended)").
- **2026-11-16**: asked on the code review's findings about a call that `xargs` runs, the developer decided that the hook denies every `task.sh`, `approved.sh` and `dev` call behind `xargs`, a help call included ("Deny all behind xargs (Recommended)"), over reading which words `xargs` may still give.
