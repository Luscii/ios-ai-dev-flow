Kind: patch
- `flow.sh` at S3, after a design review with Medium findings, gives the session's turn with revising the design first, `task.sh back S2 --reason <why>`, and the developer's acceptance of the risk as the other way, as S8's step does. It no longer stops with exit 2 or records a wait on the developer, and `review.sh architecture`'s line and its prompt to the reviewer say the same. `task.sh stage S3 completed` still refuses a Medium finding with no `--reason`.
- Migration: none.

## History

- **2026-11-09**: a design review's Medium finding is fixed first, as the candidate's is, unless the developer accepts its risk ("Fix first, like S8"), since `flow.sh` at S3 said to ask the developer first and counted a session's own revision as a wait on them, while AGENTS.md said to fix it without waiting.
