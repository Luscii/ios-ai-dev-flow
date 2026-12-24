Kind: minor

- The developer switches DevFlow for the whole repository by typing `devflow on`, `devflow off` or `devflow status` in Claude Code or Codex. It has to be the whole message, which the README and `dev install` say. A hook on each prompt answers it, so it never reaches the agent.
- Off, DevFlow's hooks refuse nothing, a merge, an approval, a push to `main` and `--no-verify` included: only the project's own hooks and GitHub's rules hold. The agent is told to leave the flow's rules, and `flow.sh start` refuses.
- `switch.default` in the config says what holds until the developer types a choice. Left out, it's on, as before.
- The agents' hook also runs before a file edit, to keep an agent from changing the switch.
- Migration: run `./Scripts/dev install`. In Codex, trust the new hook with `/hooks`, or in the desktop app's **Settings > Hooks**. To have DevFlow off until you switch it on, set `"switch": { "default": "off" }`.

## History

- **2026-12-24**: the developer switches DevFlow on and off by typing it. They asked for it after a ticket they kept off the flow couldn't get its PR from the agent: "My goal is to be able to switch on/off dev-flow when I want". It replaces a first version that held only a branch whose task was started, never released, which couldn't be switched off once a task began and still gave the agent the flow's rules.
  - Off refuses nothing, over keeping merges, approvals and pushes to `main` guarded: "I want off to mean default repo setting apply, nothing new in terms of blocking claude or other agent from merging/approving/pushing etc."
  - A hook on each prompt takes the words, over a skill that runs a script, which the agent could call too and which costs a turn.
  - One choice for the repository, over one for each branch, which this PR first had. Git has no branch during a rebase, and makes, renames and deletes them in ways the choice couldn't follow, so each needed a rule of its own. The developer: "It is acceptable that it's turned off for the whole repository at once."
- **2026-12-24**: 9.2.0 comes a day after 9.1.0, an exception to one release a month: "Yes, prepare 9.2.0". On the work project, an agent couldn't open the PR of a ticket kept off the flow, and every commit failed in a worktree the flow didn't make. The developer could still have pushed by hand, so it isn't the rule's own exception for a defect with no workaround. The rule stays.
