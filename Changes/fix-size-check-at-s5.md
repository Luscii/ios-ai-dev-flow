Kind: patch
- dev-flow's own checkout, and a fork of it at its next sync, runs the size check at S5: its `.dev/config.json` has a `size` check after `lint` that runs `./Scripts/pr-size.sh`, as an app's `check.sh` already does. A branch past the limit stops there for the developer's `PR_SIZE_OVERRIDE`, before the candidate and the local review, where the reviewer raised the missing approval as a finding no code change fixes. A project's checks don't change. The process doc's size section and the flow page's S5 name the check.
- Migration: none.

## History

- **2026-11-12**: dev-flow's own S5 gained the size check. A fork's sync of 716 counted lines reached its code review with the developer's approval given only in the chat, and the reviewer raised it as a Medium finding that neither a fix nor "accept its risk" answers. The developer chose the check in dev-flow's own config, over `task.sh candidate` refusing a size past the limit in every project, since an app's `check.sh` already checks it at S5, and over the check in the fork's config alone, which would conflict at every sync.
