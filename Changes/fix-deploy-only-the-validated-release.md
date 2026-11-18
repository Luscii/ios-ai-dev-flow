Kind: major

- `dev deploy` takes the release it ships, `dev deploy --release <version>`, and runs only in the main checkout, with no changes, at `origin/main`'s head as fetched, and only when that's the commit the release's S11 validated, naming what's wrong when it isn't. When `main` has moved past that commit, it refuses, and the commits since go in the next release's task. It records the deploy on the release's task and sets its S12 active. It ran from any checkout, at any commit, whether or not a release's task validated anything.
- S11 records the commit it validated: the one the main checkout holds before `validate-release` runs, which it still holds, with no changes, once the step ran. A checkout with changes, or one that moved while the step ran, leaves S11 active.
- The agents' hook denies each program the main checkout's `deploy` step runs, past a builtin such as `export` or `cd`, with the step's words, naming `./Scripts/approved.sh --reason "<their words>" -- ./Scripts/dev deploy --release <version>`, which runs it. The step run directly passed it with no yes at all.
- A release's `task.sh stage S12 completed` takes `--reason <the developer's words>`, and `task.sh approve <risk> --reason` records the developer's words, both checked by the agents' hook as a skip's are, so every record made in the developer's name is checked.
- `TaskState.deploy(command:commit:)` is new in the engine's public API, and a release's S11 keeps its `commit`.
- Migration:
  - A project's own documents or scripts that run `./Scripts/dev deploy` give it `--release <version>`.
  - A deploy step that runs a program other work shares, as `./Scripts/build.sh && ./Scripts/upload.sh` does, moves into a script of its own that `steps.deploy` names, since the agents' hook denies an agent each program the step runs.
  - A release whose S11 completed before the bump validates again to record its commit: `./Scripts/task.sh stage S11 active --release <version>` while its S12 is pending, then `./Scripts/task.sh stage S11 completed --release <version>`.
