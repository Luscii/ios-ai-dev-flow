Kind: minor

- `task.sh abandon --reason <the developer's words>` drops a started task whose PR will never merge. It says what goes with the worktree, the commits that aren't on `origin` and the changes no commit holds, then removes the worktree and its local branch. The developer's words go on the ticket's note, which stays ready to start again, or in the main checkout's `.dev/approved.log` for a task with no ticket. It refuses a PR that's open and a branch on `origin`, each the developer's to remove first, and a merged PR, which `merged.sh` records. The agents' hook checks its reason against the developer's words, as it does for `task.sh decide`, and its denial of a worktree's removal names the command. No step of the flow could drop a started task before: the hook denied the removal, and the developer was left the git commands.
- `suites.sh <suite>...` runs the suites named alone, as `./Scripts/suites.sh test-merged`, without the tool's Swift tests, and refuses a name that is no suite's, listing the suites there are. It ignored a name and ran every suite.
- `publish.sh` refuses a PR's body that keeps one of the PR template's own comments, as the template has it, and no other HTML comment. It refused any line with `<!--`, one the body shows as code included. No Markdown is read to tell them apart, so a comment the author writes passes, and reaches the squash commit's message.
- Migration: none.

## History

- **2026-11-17**: A task the developer drops is abandoned with `task.sh abandon`, on their words. It refuses a PR that's open and a branch on `origin` rather than remove them, and leaves the ticket ready rather than dropped, since only that attempt goes.
- **2026-11-17**: `publish.sh` refuses only the PR template's own comments in a body, and reads no Markdown. The developer chose it over a partial reading of Markdown's code, which two reviews kept finding gaps in, and accepted that a comment the author writes reaches the squash commit's message.
