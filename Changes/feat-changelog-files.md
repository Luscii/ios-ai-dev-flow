Kind: minor

- dev-flow's changelog entries wait in one file per PR, so a merge no longer makes every other open PR conflict in `CHANGELOG.md` and the process doc's History. In 3.1.0, each of those conflicts cost a merge of `main`, the checks again, and a re-publish.
  - A PR adds `Changes/<branch>.md`, its branch's name with `-` for `/`. Its first line names its kind, `Kind: patch`, `Kind: minor` or `Kind: major`. Its entry follows, and under `## History`, its dated History entries.
  - `changes.sh release`, a command of dev-flow's own checkout:
    - names the version from the largest kind;
    - writes the entries under it in the order their PRs merged into `origin/main`;
    - puts the History entries in the process doc, by date, newest first;
    - deletes the files.
  - In dev-flow's own checkout, `task.sh candidate` refuses a branch that doesn't add its file, or adds one the release couldn't read. `--no-changelog-reason <why>` says why a branch needs none, and the reviewer's handoff shows it. A release's branch needs none.
  - `TaskState.recordCandidate` gains an overload with `changelog:`, beside the signature it keeps.
  - No project migrates: none keeps a changelog, and a project's install writes no `changes.sh`.

## History

- **2026-11-07**: open PRs stop conflicting in the changelog and the process doc's History, at the developer's choice in the grilling of df-25 ("One file per PR"). Each merge of 3.1.0's six open PRs had made the others conflict there, and each conflict cost a merge of `main`, the checks again, and a re-publish.
  - The choice was made over two other fixes. `merge=union` in `.gitattributes` doesn't work, since GitHub's merge button ignores it. Keeping a branch's checks across a merge of `main` that only joined the changelog's two sides would leave the merged code unchecked.
  - History entries wait in the same files ("History too"). A command gathers them at release ("A command"), naming the version from each file's kind ("Each file says it"), and the candidate requires the file, or a recorded reason ("Require it, with a reason").
  - While a release PR is open, no other PR merges between its candidate and its merge ("Hold other merges"). The developer chose that over a check in publish and a warning in merged.sh. If one merges anyway, the release takes it in by reverting its commits, merging `origin/main`, and running the release once more.
