Kind: minor

- The developer switches DevFlow for a branch by typing `dev-flow on`, `dev-flow off` or `dev-flow status` in Claude Code or Codex. A hook on each prompt answers it, so it never reaches the agent.
- Append a local branch name to any switch command to target it from another checkout. Turning DevFlow off on `main` or `master` requires naming the branch.
- A detached worktree keeps its own choice. A new unprotected branch there inherits it unless it already has a choice.
- Off, DevFlow's hooks refuse nothing on that branch, a merge, an approval, a push to `main` and `--no-verify` included: only the project's own hooks and GitHub's rules hold. The agent is told to leave the flow's rules, and `flow.sh start` refuses.
- `switch.default` in the config says what a branch with no choice follows. Left out, it's on, as before.
- The agents' hook also runs before a file edit, to keep an agent from changing the switch.
- Each branch uses the SHA-256 digest of its full name so names such as `feat/login` and `feat-login` keep separate choices.
- Migration: run `./Scripts/dev install`. Reapply any branch choices from earlier drafts of this PR. In Codex, trust the new hook with `/hooks`. To have DevFlow off until you switch it on, set `"switch": { "default": "off" }`.

## History

- **2026-12-24**: the developer switches DevFlow on and off by a branch, by typing it. They asked for it after a ticket they kept off the flow couldn't get its PR from the agent: "My goal is to be able to switch on/off dev-flow when I want". It replaces a first version that held only a branch whose task was started, never released, which couldn't be switched off once a task began and still gave the agent the flow's rules.
  - Off refuses nothing, over keeping merges, approvals and pushes to `main` guarded: "I want off to mean default repo setting apply, nothing new in terms of blocking claude or other agent from merging/approving/pushing etc."
  - A hook on each prompt takes the words, over a skill that runs a script, which the agent could call too and which costs a turn.
