Kind: patch
- In a clone with another remote beside `origin`, such as a fork's `upstream`, every `gh` call the flow makes, `publish.sh`'s, `merged.sh`'s and `mark-viewed.sh`'s, names `origin`'s repository in `GH_REPO`, so the PR opens where the branch was pushed and the clone needs no `gh repo set-default`. `gh` took the other remote's repository before, and opened nothing. A clone with only `origin` runs `gh` as before.
- When `gh` opens or updates no PR, `publish.sh`'s error gives `gh`'s own message as the cause, where it gave none.
- Migration: none.

## History

- **2026-11-11**: the flow names `origin`'s repository to `gh`, at the developer's triage ("Name origin to gh"), over a `doctor.sh` warning that names `gh repo set-default`. In a fork's clone, `publish.sh` pushed the branch to `origin` and `gh` then looked for it in `upstream`'s repository. Only a clone with another remote is told, since `gh` reads an ssh host's alias from a remote's URL and not from `GH_REPO`.
