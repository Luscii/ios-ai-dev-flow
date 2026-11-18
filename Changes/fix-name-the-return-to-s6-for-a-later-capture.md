Kind: patch

- `publish.sh` refuses a screenshot that isn't one of the candidate's captures by listing the candidate's own. For a capture of the candidate's source kept after the candidate was recorded, it names `task.sh back S6 --reason <why>`, which records a new candidate with the capture for the reviewer to read and reruns no check the commit passed. It no longer points at `evidence.sh list`.
- `evidence.sh list` marks a current capture that the task's last candidate of that source didn't record as kept after that candidate, with the same return to S6.
- Migration: none.
