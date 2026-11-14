- `wt.sh new` syncs a new worktree's untracked files (`sync-worktrees` skill),
  installs its framework and generates its workspace. Then, for a ticket with
  something to preview, connect to Xcode's MCP server and open the worktree's
  workspace (`validate-ui` skill, Previews first). A ticket whose criteria involve
  nothing on screen, such as a version bump, skips it. Xcode serves a workspace only from a folder the developer permitted, and
  `sudo xcrun mcp-server allow-folder <main checkout> --always` permits the
  repository once, every worktree under it included. When Xcode asks anyway, as
  on a new Mac or after its permissions are reset, or `flow.sh start` refuses with
  exit 2 for it, push a notification, ask the developer to run that command, and wait
  for it before anything else.
- User-facing work that spans more than one PR, or shouldn't ship in the next
  release, goes behind a development flag, a case of the enum the config's
  `flags.type` names (the project's `adding-feature-flag` skill, when it has one).
  Launching a feature deletes its flag.
- A SwiftData schema change gets its own PR, and only after the developer approves the
  model design. Where the config's `schema` risk lists its `ownPR`, S4 refuses a
  change on other paths unless `--shared-pr <why>` says why it lands with it.
- What a screen shows follows Apple's Human Interface Guidelines and the patterns of
  Apple's own apps: a plan that changes it is designed with the `ux-design` skill,
  and a choice that differs from Apple's (a custom control, a third-party library, a
  pattern no Apple app uses) states a reason that outweighs keeping it up through
  every OS release, in the plan and the spec, or in the PR without one.
- Check a UI change in its previews first, rendered through Xcode's MCP server from
  the worktree's workspace, and go to the simulator only for what previews can't
  show (`validate-ui` skill). If previews are unavailable, say so and which
  simulator check stood in. A change is visual when anything a screen shows
  changes; when unsure, treat it as visual. Check its screenshots against the
  `ux-design` skill's audit checklist, keep them as the candidate's captures
  (`evidence.sh`), each captioned with what it shows, and once the PR is open, present
  the page of them `publish.sh` writes to the developer: as an Artifact when you have
  an Artifact tool, as Claude does, and otherwise opened locally, with its path. The
  page never goes on the PR.
- When the project has datasets (`.dev/datasets.md`), a simulator check's test data
  comes from one (`validate-ui` skill): when a check needs rows no recipe has, the
  same PR adds or extends a recipe and lists it there, and leaves no hand-made rows.
  Without datasets, a check types its rows in through the app on a fresh install,
  and leaves none behind in a store the developer keeps.
- Before `merged.sh`, close the worktree's workspace in Xcode
  (`XcodeCloseWorkspace`): it refuses while Xcode has it open, and its after-merge
  step, `./Scripts/clean-derived.sh` in an app, deletes the worktree's DerivedData
  and simulators.
- `run.sh` and `test.sh` may wait for a simulator: the Mac takes a set number of
  booted ones across every project's sessions, and a script boots one only once a
  slot is free, saying meanwhile which simulators hold them. Let it wait, unless it
  names this checkout's own among them: the session frees those with
  `./Scripts/simulators.sh shutdown` once no check here is running, and a subagent
  returns the wait to it, shutting none down. When a wait fails, after 30 minutes,
  note it on the task (`task.sh note`) and take it to the developer: never work
  around it with `simctl boot`. `./Scripts/simulators.sh boot` boots the
  checkout's simulator, `--ipad` its iPad and `--watch` the phone with its paired
  Watch, waiting the same way, as an install that keeps the app's data needs.
- Never build for or deploy to a real device unless the developer explicitly asks.
- A release archives a clean `main` commit. After its App Store upload, the developer
  tags that commit `v<version>` and pushes the tag, since no agent pushes; the
  `release-notes` skill starts from the previous tag. S12 is the developer's: the
  upload, and watching the release once it's out.
