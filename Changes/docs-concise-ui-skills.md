Kind: patch
- Migration: none, but for a project's `.dev/skills/validate-ui.md` that names one of the skill's sections by its old name: Run on simulator is now Run on the simulator, Reach a screen and Inspect are Drive and inspect the app, and The Mac is the skill's `mac.md`.
- The `validate-ui`, `opening-pr` and `ux-design` skills, which every UI change runs through, are about a third shorter: each step is a command, a rule AGENTS.md or the process doc owns is a pointer to it, and they carry no history. `validate-ui` falls from about 7,500 tokens to 4,250, and `opening-pr` from 4,050 to 2,700, counted as characters over four.
- `validate-ui`'s steps on the Mac move to `mac.md` beside it, which a check reads only when it reaches the Mac.
- `opening-pr`'s capture command gives `--sources` beside `--caption`, as the candidate's check of the changed previews needs.
- Each of the three descriptions says what triggers its skill, and which skill takes the neighbouring case: a merged PR is `run-review`'s, the running app `validate-ui`'s, design advice `ux-design`'s, and a real device `deploy-device`'s.

## History

- **2026-11-13**: the skills a UI change runs through, `validate-ui`, `opening-pr` and `ux-design`, state each step as a command, point to the owner of each rule they shared with AGENTS.md and the process doc, and carry no history, and `validate-ui` keeps its Mac steps in a file a check reads only for the Mac, as the developer chose at the 3.7.0 audit's review of the prompts ("Take them all").
