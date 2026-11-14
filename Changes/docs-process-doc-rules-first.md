Kind: patch
- Migration: none. A project's `Docs/development-process.md` links to the framework's, so the bump brings the reordered doc.
- The process doc puts its rules first, from Vision and design, From idea to tickets, Trunk, Pull requests, Size limit, Tickets, Feature flags and Schema changes to Working with the developer, Reviews, Before opening a PR, The run's review and Releases, and its reference after them: Task progress, Guardrails, Parallel agents, Gates, Previews first, Test data and Review material. The section names and phrases the code, the README and the templates cite are kept.
- Each rule it gave in several places is in one, which the others point to: the developer's change at S9, a fix's route and its rounds, what `merged.sh` does, the start's refusals, the idle step, a conflict with `origin/main`, the captures' page, and what a review reads. Viewed files says that `publish.sh` runs `mark-viewed.sh`, as it does, where it said the agent ran it.
- The reasons its rules gave inline, and the dated decisions and measurements beside them, are left to the History, which gains those it lacked.
- The doc falls from about 22,700 tokens to 19,800, counted as characters over four: its rules from 8,200 to 6,650, and its reference from 14,500 to 13,150.

## History

- **2026-11-13**: the process doc puts its rules before its reference, and each rule it repeated has one place, which the others point to, as the developer chose at the 3.7.0 audit's review of the prompts ("Take them all"). The reasons its rules gave inline that the History lacked are these:
  - The reviewer is of another family by default, since a model shares its own blind spots, and the agents run two rounds of fixes at most on their own, so two agents never go back and forth while the developer is away.
  - An agent's review of an open PR is one review with the `COMMENT` event, since agents act as the developer on GitHub, and a PR's author can't approve it or request changes.
  - Bugs on the same screen or Kit share a ticket, since the reviewer reads the area once and can see how the fixes interact, while a bundle of unrelated fixes reviews worse, and reverting one would revert them all.
  - Estimates had run 10–50% low, and one refactor estimated at 340 lines counted 834, its moved code counted as added.
  - A SwiftData schema change can't hide behind a flag, since the local store migrates at launch, and in an app that syncs, CloudKit's production schema only allows additions.
  - A worktree is addressed by absolute paths, since a `cd` that didn't run once wrote a worktree's change into the main checkout, and a decision's question stands on its own, since the dialog may hide the chat around it.
  - The agent asks the developer to run `/compact` after a merge, since agents can't run it themselves, and clearing the session instead would drop the whole conversation.
  - A change is treated as visual when unsure, since captures nobody needed cost a few minutes, while missing ones leave the review and the developer without the change to look at.
  - Previews come before the simulator, since a preview renders straight from the build, with no install, launch, dataset load or taps to reach the screen, and one call renders it in dark mode, at an accessibility text size or in another language, while a simulator check costs a run, a dataset load and often hundreds of screenshots.
  - Tests run on a simulator of the checkout's own, since while they ran on the app's, the agent had to boot it again and reinstall the app after every run before taking screenshots.
  - The process scripts' own tests run only when `Scripts/` changed, since they can take minutes: a product PR pays nothing for them, and a process PR pays them once per candidate.
  - There are no release branches, since unfinished work is already hidden behind flags.
