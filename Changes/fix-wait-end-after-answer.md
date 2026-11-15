Kind: patch
- `task.sh wait end` passes once the command that recorded the developer's answer has ended the wait, and says so: "The wait on the developer's answer ended already, with the command that recorded it." It refused with "Nothing is waiting on the developer" after `task.sh decide`, `answer`, `approve`, `stage`, `switch` or `back` ended a wait that `task.sh wait start` began, though AGENTS.md's rule says to run it once the developer answers. It still refuses when there's no wait to end.
- Migration: none.

## History

- **2026-11-15**: `task.sh wait end` passes once the developer's answer has ended the wait, they decided at the triage of dev-flow-142 ("wait end passes"), over the rules naming the seven commands that end a wait, which would leave an agent to remember them.
