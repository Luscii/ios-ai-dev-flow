Kind: patch
- A review's clean environment takes `CLAUDE_CONFIG_DIR` and `CODEX_HOME`, the config folders claude and codex sign in under, from the session's shell whenever it sets them, beside `HOME`, `PATH`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR` and `LANG`. So a reviewer signs in to the session's accounts, and doctor's check of the reviewers' sign-in passes, with no `DEV_FLOW_REVIEWER_ENV` naming them. Before, a computer whose CLIs sign in under a folder the shell names, as with `CLAUDE_CONFIG_DIR=~/.claude`, under which claude keeps a sign-in apart from the one it has with no variable, needed that line in each checkout's `.dev/.env`, and one that names only these two can go. `DEV_FLOW_REVIEWER_ENV` stays for what else a reviewer needs, such as a proxy or a token, and doctor's warning of a reviewer signed out names it for that.
- Migration: none.

## History

- **2026-11-15**: a review takes the config folders claude and codex sign in under, `CLAUDE_CONFIG_DIR` and `CODEX_HOME`, from the session's shell, the developer decided at the triage of dev-flow-144 ("Pass both folders"), over a `DEV_FLOW_REVIEWER_ENV` that `~/.config/dev-flow/settings` gives once per computer, which would leave each computer a line to set and keep. The folders name the CLIs' accounts, not the session's state, which the clean environment still keeps from the reviewer.
