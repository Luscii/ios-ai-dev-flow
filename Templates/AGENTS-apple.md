
### In an Apple project

- For a ticket with something to preview, connect to Xcode's MCP server and open the worktree's workspace right after the worktree is set up (`validate-ui` skill). A ticket with nothing on screen, such as a version bump, skips it.
- When Xcode asks for permission, push a notification, ask the developer to run `sudo xcrun mcp-server allow-folder <main checkout> --always`, and wait for it before anything else.
- When the config gives `flags`, put user-facing work that spans more than one PR, or shouldn't ship in the next release, behind a development flag, a case of the enum its `flags.type` names (the project's `adding-feature-flag` skill, when it has one).
- Delete a feature's flag when you launch the feature.
- When the config's risks name a schema change (`./Scripts/config.sh risks` lists them by id), give such a change its own PR, after the developer approves its model design: `./Scripts/task.sh approve <risk id> --reason <what they approved, and where>`.
- Design what a screen shows by Apple's Human Interface Guidelines and the patterns of Apple's own apps. Design a plan that changes a screen with the `ux-design` skill.
- Give a choice that departs from Apple's, such as a custom control, a third-party library or a pattern no Apple app uses, a reason that outweighs keeping it up through every OS release. Write the reason in the plan and the spec, or in the PR when there are none.
- Check a UI change in its previews first, through Xcode's MCP server from the worktree's workspace, and in the simulator only what previews can't show (`validate-ui` skill).
- When previews are unavailable, say so, and say which simulator check stood in.
- Treat a change as visual when anything a screen shows changes, and when unsure.
- Check a visual change's screenshots against the `ux-design` skill's audit checklist.
- Keep a visual change's screenshots as the candidate's captures once its code review is answered: `./Scripts/evidence.sh add <preview|simulator> <image>... --caption <what it shows> --sources <path>...`, then `./Scripts/task.sh captures`.
- Once the PR is open, present the captures' page `publish.sh` writes to the developer: as an Artifact when you have the tool, or else opened locally, with its path. Never put it on the PR.
- Take a simulator check's rows from the project's datasets when `.dev/datasets.md` lists them, never hand-made ones (`validate-ui` skill).
- Never boot a simulator with `simctl boot`. Boot it through the scripts, which boot it at once and wait until it finished booting:
  - `./Scripts/run.sh` boots the checkout's simulator to run the app.
  - `./Scripts/simulators.sh boot` boots it with no app to run, as an install that keeps the app's data needs. `--ipad` boots its iPad, and `--watch` the iPhone with its Watch.
- Never build for or deploy to a real device unless the developer explicitly asks.
- A release archives a clean `main` commit.
- After a release's App Store upload, ask the developer to tag it. On their yes, tag that commit `v<version>` and push the tag with `git push origin v<version>`. The `release-notes` skill starts from the previous tag.
- S12 is the developer's: the upload, and watching the release once it's out.
