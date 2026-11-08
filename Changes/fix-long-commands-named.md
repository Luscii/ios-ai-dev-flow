Kind: patch

- The process doc's background-task rule covers a command that can run past about ten seconds, where it said one that takes minutes, which left the agent to guess. It now names the usual ones:
  - `flow.sh` when it runs the S5 checks or a review;
  - an S5 check run on its own: the suites, an app's build and test, and even `format.sh`, `lint.sh`, `swift build` and `swift test`, which take about ten to thirty seconds;
  - `install.sh` and `doctor.sh` when they build the tool;
  - `merged.sh` in an app, whose after-merge step deletes the worktree's DerivedData and simulators.

## History

- **2026-11-07**: the background-task rule names the usual long commands, and its bar drops from minutes to about ten seconds, at the developer's choice: "Name them, in 3.2.0", then "Widen it, do it next".
  - An app's `merged.sh` ran in the foreground for minutes, since its after-merge step deletes DerivedData, and stayed listed as running in the Claude app.
  - Then a 30-second foreground call of `format.sh` and `lint.sh` stayed listed as running for over three hours after it ended, while the session's 36 background tasks all ended normally in the same panel.
