Kind: minor

- An entry of `size.uncounted` can be a pattern, `{"pattern": "<pattern>"}`, which leaves out of the size every path it matches. The pattern is matched over the path from the root, as `size.tests` is, so one entry covers every Kit's folder, such as `{"pattern": "^[A-Za-z]+Kit/SourceryTemplates/"}`. In 3.1.0, a project listed each Kit's folder as its own prefix, and a new Kit's folder counted until someone added its line.
  - A string entry is still a path prefix, as before. `mark-viewed` ticks what a pattern leaves out, as it does what a prefix leaves out.
  - `task.sh start` refuses an entry that's neither a string nor `{"pattern": …}` with a pattern that compiles, which would leave nothing out.
  - `Project` gains `uncountedPatterns`, beside the `uncounted` prefixes it keeps.
- Migration: none. A project that lists a folder for each Kit can replace them with one pattern.

## History

- **2026-11-08**: `size.uncounted` takes a pattern beside its path prefixes, as the developer chose on 2026-11-07 ("Yes, in 3.2.0"). Before two projects moved onto the framework, their own copies of the flow left out every Kit's folder of one kind with a single pattern. 3.1.0's prefixes could only list those folders one by one.
  - A pattern is an object entry, `{"pattern": …}`, which the developer chose over two other forms. A string starting with `^` was rejected, since a pattern written without its `^` would read as a prefix that matches nothing. Treating every entry as a pattern from the path's start was rejected too, since it would make a `.` or a `(` in a folder's name a wildcard or a group.
