Kind: patch

- `merged.sh` ticks the ticket's own task line: the first whose first link is the ticket's note, as the `writing-tickets` skill writes it after the title. It took the first task line that links the note, open or ticked, so a ticked to-do of the developer's whose answer linked the note left the ticket's own line open. A backlog with no such line is refused before anything changes, as one with no line was.
- The `contracts` risk's `publicAPI` detector leaves a stored property's value out of its signature when it declares its type: the lines inside the brackets its `=` opens, binding by binding, while a line one closes on, where another binding may start, still counts. A change to the entries of a list such as the engine's `Tool.commands` or `Apple.commands`, a command's summary or a new command, read as a change to the engine's public API, since the list's brackets kept the signature open. A property whose type is inferred keeps its value in its signature, since the value gives the type.
- `writing-tickets`: a ticket's acceptance criteria name its own outcome, never what the flow requires of every PR, such as its checks passing, or its `Changes/` file in the framework's own checkout, and a criterion that asks for what the process has since replaced follows the process, with a Comment saying so. A task line's first link is the ticket's note, which `merged.sh` finds it by.
- Migration: none. A backlog line that links another note before the ticket's own, which the `writing-tickets` skill never writes, gets the ticket's link first.

## History

- **2026-11-08**: the run reviews' first five findings, which the developer triaged into one fix before 3.2.0 ("One ticket, all five"):
  - `merged.sh` ticks the ticket's own task line, the first whose first link is its note, after a ticked to-do whose answer linked the note kept a merged ticket's line open.
  - The `publicAPI` detector leaves a typed stored property's value out of its signature, after a command's new summary in the engine's list cost a task a return to S1.
  - A ticket's criteria name its own outcome, never what the gates require of every PR, after four tickets written before `Changes/` asked for `CHANGELOG.md`'s Unreleased.
  - doctor and validate-ui name Device Control and Data Access, the list macOS 27.2 shows for Accessibility, as the developer chose, without a command that makes macOS ask ("Rename only").
