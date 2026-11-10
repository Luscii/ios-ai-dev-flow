Kind: minor
- In dev-flow's own checkout, `task.sh candidate` refuses a branch that adds its changelog entry, a change every project sees, and changes neither `README.md` nor the flow page, `Docs/development-flow.html`. `--no-pages-reason <why>` says why neither page describes what the branch changed. The candidate records the reason, the reviewer's handoff shows it so the reviewer can check it, and the run's review lists it as an anomaly. A branch that adds no entry, a release's among them, needs no page changed, and a project's checkout refuses the option, as it refuses `--no-changelog-reason`.
- Migration: none. The gate runs only in dev-flow's own checkout.

## History

- **2026-11-10**: in dev-flow, a branch that adds its changelog entry also changes the README or the flow page, or says why neither describes its change (`--no-pages-reason`), at the developer's triage ("Gate with a reason"). Every PR from #48 to #55 changed what the pages describe and updated neither, until the 3.5.0 release refreshed them at the developer's request. A rule for the agents alone, or a refresh at each release, would have left the pages to drift between releases.
