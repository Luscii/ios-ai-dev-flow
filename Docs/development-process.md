# Development Process

How changes reach `main` in a project on dev-flow-work, for the developer and for coding agents alike. [AGENTS.md](../AGENTS.md) carries the hard rules; this document explains them. Both come from dev-flow-work, the framework every project pins by version, so a rule here is the same in every project. The rules come first, from [Vision and design](#vision-and-design) to [Releases](#releases), and the reference after them, from [Task progress](#task-progress) to [Review material](#review-material). The dated decisions behind the rules are in dev-flow-work's own `Docs/development-history.md`.

dev-flow-work has options for a project that shares its repository with people who don't use the flow, each off when left out: `Docs/options.md` in the framework's files, `.dev/framework/Docs/options.md` from a project.

Where to look, by what you want to know. A name in quotes is a bold lead of the section it's in:

| What you want to know | Where it is |
|---|---|
| How a PR's size is counted, and how to go past the limit | [Size limit](#size-limit) |
| When to ask the developer, and what is theirs alone | [Working with the developer](#working-with-the-developer) |
| How to start a task, and what the start refuses | "Start and resume" and "What the start refuses" in [The task](#the-task) |
| What each stage's command needs, refuses and records | [The stages](#the-stages), by "S1" to "S8" |
| How to take and record a visual change's captures | "Captures" and "`task.sh captures`" in [The stages](#the-stages), and [Previews first](#previews-first) |
| How to fix a review's finding, and how many rounds run | "A fix's route" and "Two rounds of fixes" in [The reviews and their findings](#the-reviews-and-their-findings) |
| How to leave a finding unfixed | "The developer's decisions" in [The reviews and their findings](#the-reviews-and-their-findings) |
| A change the developer asks for on the PR | "The developer's change at S9" in [The reviews and their findings](#the-reviews-and-their-findings) |
| What `publish.sh` refuses, pushes and writes | "Publishing the candidate" in [The PR and the merge](#the-pr-and-the-merge) |
| What to do once the PR merged | "After the merge" in [Pull requests](#pull-requests), [The run's review](#the-runs-review), and "Recording a merge" in [The PR and the merge](#the-pr-and-the-merge) |
| Where `flow.sh` stops, and its exit codes | "Each `flow.sh` run" in [The flow](#the-flow) |
| The ticket's note changed under a started task | "The ticket's note" in [The flow](#the-flow) |
| What the hooks deny, and what they let through | "What the hook denies" and "Failing open" in [Guardrails](#guardrails) |
| Which reviewer and which review command run | "A review command" in [Reviews](#reviews) |
| Which simulator a checkout uses, and how one boots | [Simulators](#simulators) |
| What an app's `check.sh`, `build.sh` and `test.sh` do | [Gates](#gates) |
| How a colleague's PR is reviewed, and how its comments are posted | [Reviewing a peer's PR](#reviewing-a-peers-pr) |
| What `publish.sh` leaves in the worktree beside an open PR | [Review material](#review-material) |

## Vision and design

The project's vision is the developer's: what the project should be, and the principles its choices are judged by. It's the Vision section of the project's AGENTS.md, the Principles section of dev-flow-work's own, or `Docs/vision.md` in full when the project has one. A choice that departs from it states its reason in the plan and in the spec's Implementation Decisions, or in the PR body when there's no spec.

A project with screens also has design guidelines for what they show, which its AGENTS.md names: in an Apple app, [Apple's Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/) and the patterns of Apple's own apps, which the `ux-design` skill applies. They're checked at three points:

1. **Planning**: a feature plan that changes what a screen shows is designed by them, with the `ux-design` skill where the project has it.
2. **Building**: before a visual change's captures go to their review, the implementing agent checks them against the guidelines, with the `ux-design` skill's audit checklist where the project has it. It fixes what fails, or says in the PR why it stays.
3. **Review**: the reviewer checks the diff against the vision, and a visual change's screenshots and views against the guidelines (see [Reviews](#reviews)).

## From idea to tickets

Every new feature (a new screen, flow, or model, or anything needing more than one ticket) goes through these steps before any code is written:

1. **Grill**: the `grilling` skill interviews the developer about the idea until both sides share an understanding of it.
   - It asks one question and one topic at a time, in place of the rounds of numbered questions the skill asks.
   - The skill comes from github.com/mattpocock/skills, which a new computer installs (dev-flow-work's README, under "A new computer").
2. **Plan**: the agent presents a plan in the chat, never in plan mode (Claude's or Codex's), and the developer approves it. A plan that changes what a screen shows is designed with the `ux-design` skill (see [Vision and design](#vision-and-design)).
3. **Spec**: the `writing-spec` skill writes the approved plan as a spec note in the vault's `specs/` folder. The spec's Implementation Decisions section records the decisions.
4. **Tickets**: the `writing-tickets` skill proposes a breakdown into tickets of one PR each (see [Tickets](#tickets)), and the developer approves it.
   - Once they approve it, the skill writes the ticket notes in `issues/` and their task lines in the backlog, `<folder>-tasks.md`.
   - Both are in the vault folder `./Scripts/config.sh vault` prints.
5. **Code**: work starts from the first unblocked ticket.

Bug fixes, chores, and small single changes skip this flow, and go straight to one ticket.

A trivial chore has no ticket:

- It starts with `flow.sh start --no-ticket`.
- Its `--context` is a short note of its why and what done looks like, in a file outside the worktree, which every review reads.
- Its PR says None under Ticket.

## Trunk

`main` is the trunk, and it is always releasable: it builds, its tests pass, and unfinished user-facing work is hidden behind a flag.

- Every change goes on a short-lived branch cut from `origin/main` and lands through a pull request. Nobody commits to `main` directly.
- Name branches `<type>/<kebab-slug>`, where type is one of `feat`, `fix`, `chore`, `refactor`, `docs`, or `test`, or one the project's `branches.types` lists in their place.
- Open the PR within 2 days of creating the branch. Review time isn't capped. If the work won't fit in 2 days, land what's done behind a flag and continue on a new branch. `flow.sh` warns of a task two days old without a PR on every run.
- Rebase onto `origin/main` only when the branch conflicts with it, since squash merge doesn't need an up-to-date branch. Rebase before the candidate, since a rebase makes a new one. `task.sh candidate` and `publish.sh` refuse a branch that conflicts.
- Don't stack branches. The next slice of a feature starts from `main` after the previous PR merges. While a PR waits for review, pick up an independent ticket.

## Pull requests

- **Title**: a plain imperative sentence that describes the outcome, such as "Show the saved filter when the list reopens". No `feat:` prefixes. The title becomes the commit subject on `main`.
- **Body**: fill in every section of [the PR template](../.github/pull_request_template.md). The body becomes the commit message on `main`.
- **Opening**: the agent opens the PR without waiting to be asked, once the final local gate passes and the developer has answered its open questions (see [Before opening a PR](#before-opening-a-pr)).
- **Merging**: only the developer merges. Agents open the PR, take what the developer asks for through the checks again (see [Reviews](#reviews)), and stop.
- **Merge method**: squash merge only, of the PR's title and description, and GitHub deletes the branch on merge. The repository's GitHub settings allow only that, which `dev doctor` checks.
- **After the merge**: when the developer says a PR merged, the agent does three things, in order:
  1. It reviews the run (see [The run's review](#the-runs-review)).
  2. It runs `./Scripts/merged.sh` in the PR's worktree ("Recording a merge" in [The PR and the merge](#the-pr-and-the-merge)).
  3. It ends its reply by asking the developer to run `/compact`, so the next ticket starts from a short context.

## Size limit

A PR's size is the lines it adds, every file's, counted against the merge base with `origin/main`. A project's `size.command` gives the count in its place (`options.md`).

- Tests, fixtures, generated files, docs and the development process count as code does.
- `pr-size.sh` fetches `origin/main` first, and warns when it can't.

These count nothing:

- Deleted lines, so removing a flag or dead code is free.
- A moved or renamed file's unchanged lines, by git's rename detection.
- A binary file, whose lines git doesn't count.

Code moved into a new type or file still counts every moved line as added, since git sees a move only when a whole file moves. Estimate a refactor at the size of what it moves, not of what it changes.

The two numbers are in `.dev/config.json`, and a project's numbers are its own:

- The **size target**, `size.target`, is 600 lines unless the config says. A ticket is estimated at the target at most.
- The **size limit**, `size.limit`, is 1000 lines unless the config says. It's the hard limit: a PR can land bigger than its estimate, up to the limit.

**The tests rule** is what the flow takes for a test:

- a path in a `Tests` or `tests` folder, or in a folder named like `KitTests`;
- a path the config's top-level `tests` pattern matches, such as a package of helpers only tests use.

S4's tests gate reads this rule. A recheck's coverage reads it too, and leaves out the tests a fix changes.

**`./Scripts/pr-size.sh [--up-to <count> --reason <what they said>] [<commit>]`** prints the count against the target and the limit.

- It counts the commit named, or without one the working tree, with its uncommitted and untracked files.
- It reads the target and the limit from the config the task started with, as every gate reads them. A branch's own edit of them applies from its next task on. A checkout without a task reads its own config.
- S5's checks run it: an app's `./Scripts/check.sh`, and dev-flow-work's `size` check.
- `publish.sh` runs it before it pushes anything, and the `pre-push` hook runs it too.
- Each of these stops a branch past the limit.

**Past the limit**, split the PR. Going past it is the developer's decision, recorded once on the task:

1. The agent asks the developer to approve a count, with room for the local review's fixes.
2. On their yes, it runs `./Scripts/pr-size.sh --up-to <count> --reason <what they said>` in the worktree, the two options together.

What the approval does:

- It records their reason, that count and the commit, whatever the size is now, so a yes given while the size is still within the limit holds.
- A count within the limit records nothing, and says so.
- A count below the size fails the check.
- Every later size check of the task passes up to that count, the `pre-push` hook's included.
- A size past that count needs their approval again.
- The checklist, the reviewer's handoff and the PR's Local review section show the count, with their reason.

Agents never squeeze code to get under a number.

## Tickets

Work is tracked in the Obsidian vault, not on GitHub. The `writing-tickets` skill has the ticket and task-line formats.

**The vault's folder**: each clone sets the folder of the project's notes in its main checkout's `.dev/.env`, which git ignores, as `DEV_FLOW_VAULT=<the folder>`, a whole path from `/` or `~/`.

- Every worktree reads it there.
- `./Scripts/config.sh vault` prints it.
- `dev doctor` warns when it's missing.

The rules of a ticket:

- **Size**: one ticket is one PR, so tickets are sized **from 150 added lines up to the size target** (see [Size limit](#size-limit)).
  - Work in the same area, on the same screens or Kits, is combined into one ticket rather than left as several small ones.
  - A ticket under 150 lines is fine only when it must land alone: a schema change, an urgent fix, or nothing else nearby.
- **Bugs**: bug tickets on the same screen or Kit are bundled into one ticket. An unrelated bug, or an urgent one, lands alone.
- **A PR that bundles fixes**: each fix is its own commit, has its own section in the PR body, and has its own labelled screenshots, so each can be reviewed on its own.
- **Combining written tickets**: they become one note that carries every acceptance criterion.
  - Each note it replaces gets `status: superseded` and a link to the new note.
  - The `⛔` ids that pointed at the replaced notes point at the new one.
- **Splitting**: when a ticket's estimate comes out over the size target before any code, or the work heads past the limit partway through, stop and propose a split (new ticket notes and task lines) before writing more code.
  - A ticket whose task already started is narrowed in place: its note keeps the part the task goes on with, and the rest goes into the new notes and lines.
  - The task isn't restarted. It takes the note as it is now: at S1, when `task.sh classify` classifies it, and later, with `task.sh back S1 --reason <what changed>`, or `back S2` once S3 has a result ("The ticket's note" in [The flow](#the-flow)).
- **The PR**: the PR body names the ticket note.
- **Closing**: a ticket closes on its PR's merge, not the release.
  - `merged.sh` marks it done ("Recording a merge" in [The PR and the merge](#the-pr-and-the-merge)).
  - It records the PR's counted size against the `estimate:` in the note's frontmatter, which comes from the breakdown the developer approved.

## Feature flags

In a project whose config gives `flags`, a flag is **required** when a user-facing change spans more than one PR, or when a finished change shouldn't ship in the next release. Bug fixes, refactors, and code the UI can't reach yet don't need one.

- **Kind**: unfinished work hides behind a local development flag.
  - A flag is a case of the enum the config's `flags.type` names.
  - It's read synchronously, and is off by default in every build.
  - Without `flags` in the config, `run.sh --flag` refuses.
- **Turning one on**: a Dev build can switch a flag on with `./Scripts/run.sh --flag <name>`, or in the app's developer tools when it has them.
  - The Dev builds are the config's `devBundleID`, built in its `project.configuration`, and the Dev TestFlight app.
  - Prod builds always read every development flag as off.
- **Remote flags**: a remote flag service, when the app has one, is a separate, remote mechanism. It is not for hiding unfinished work.
- **Gates**: a flag gates entry points only, meaning the places where a user reaches the feature. It's injected through the constructor like any other service.
- **Tests**: every gate is tested with the flag off (the entry point is hidden) and on (it's reachable).
- **Launch means delete**: shipping a feature is a "Launch \<feature\>" PR that deletes the flag and its off path. No development flag survives its launch. Each flag's doc comment names its ticket.

The project's `adding-feature-flag` skill, when it has one, has the steps.

## Schema changes

SwiftData schema changes can't be flagged: the local store migrates at launch, so a schema change on `main` ships with the next release, whether or not its feature is still hidden.

- A schema change gets its own PR, touching only the paths it needs, such as the models, their tests and the datasets: a rule no script checks.
- The developer approves the model design in the spec's Implementation Decisions before any code is written.
- Treat it as final from the moment it merges. Follow the project's `swiftdata-models` skill, when it has one.

## Working with the developer

No rule of the flow lives in an agent's memory: a rule the developer gives goes into the repository, in its docs, a skill or a script.

- `dev install` turns Claude's auto memory off in every checkout: `autoMemoryEnabled: false` in `.claude/settings.json`, or a private layer's `.claude/settings.local.json`, among the keys already there, so Claude neither reads nor writes it there.
- `dev doctor` fails a checkout without that key, or whose local settings turn the memory back on.

How the agent and the developer work together:

- **A decision that's the developer's** is asked as a question that stands on its own, with two to four options, the recommended first.
  - The agent asks it with the CLI's question tool where it has one, such as Claude's `AskUserQuestion`, and in the chat otherwise.
  - Up to four decisions go in one ask, as soon as the agent knows them, so a developer who's away comes back to them once.
  - The agent goes on with what doesn't depend on the answers.
  - A grilling stays one question and one topic at a time.
- **The developer steps in only** to answer the agent's questions, to make their decisions, and to review and merge the PR at the end.
  - Besides those, only a computer's one-time setup and `/compact` after a merge are theirs. The setup is such as a CLI's sign-in, Codex's trust of the hooks or a macOS prompt, which `doctor` lists.
  - No message hands them a command to run.
  - A step that's theirs is a question: a size past the limit, the repository's settings, a branch's removal, a project's release tag, or a GitHub release of a tag that exists.
  - On their yes, the agent runs the step itself: a size past the limit with `./Scripts/pr-size.sh --up-to <count> --reason <what they said>` (see [Size limit](#size-limit)), and the others as their own commands.
  - A project's release tag is one tag of a version, `v<version>` as an app's or `<version>` as a package's, of a commit on `origin/main`. It's pushed alone: `git push <remote> <tag>`.
  - Merging, approving or queuing a PR, opening a started task's outside `publish.sh`, and pushing to `main` are no agent's.
- **A `--reason` that records the developer's decision** gives the agent's account of what they said, which the PR shows for their check at the merge. The reasons of `task.sh decide`, `answer`, `back --by developer` and a stage's skip are such.
- **A worktree's file is named by an absolute path, by `git -C`, or after a `cd <absolute path> &&` of the call's own**, never by a path that relies on the directory an earlier call left.
  - A shell's directory may not carry over to the next call, and an agent's CLI may put it back in the main checkout.
  - An edit made that way lands in the main checkout, whose tree no worktree's task changes.
  - No script checks this rule.
- **A command that can run past about ten seconds** runs as a background task where the CLI has one, such as Claude's `run_in_background`, and the agent waits for its notification that it ended. The usual ones:
  - `flow.sh` when it runs the S5 checks or a review;
  - an S5 check run on its own: the suites, an app's build and test, and even `format.sh`, `lint.sh`, `swift build` and `swift test`;
  - `install.sh` and `doctor.sh` when they build the tool;
  - `merged.sh` in an app, whose after-merge step deletes the worktree's DerivedData and simulators.
- **A review ticket**, which changes no code, runs without `flow.sh`:
  1. The agent works in a detached worktree at `origin/main`, made with `git worktree add --detach .worktrees/<slug> origin/main`.
  2. It records its findings in the ticket's Comments. It records there too what the flow itself broke or needed a workaround for, since it has no task to note it on.
  3. It proposes the tickets that fix the findings, for the developer's approval.
  4. Once they approve them, it removes the worktree with `git worktree remove`. The worktree holds no task's records.

### Notifications

The implementing agent pushes a notification to the developer's phone, if it has a push tool, at two moments:

- where `flow.sh` stops with exit 2 for what only the developer decides;
- at S9, once the PR is open.

What reaches the phone:

- Claude's `PushNotification` is a push tool. It reaches the phone while Remote Control is connected.
- Codex has no push tool, and skips this.
- Questions in the middle of a ticket reach the phone through Claude Code's own "Push when actions required" setting.

## Reviews

Every change is reviewed by the reviewer before its PR opens.

- **The reviewer**: `.dev/config.json` names each family's reviewer, and an edit there applies to new tasks.
  - The reviewer is of another family by default: a GPT model reviews what a Claude session builds, and a Claude model what a Codex session builds. Both are at high effort to start with.
  - A reviewer of the session's own family, the same model included, needs the config's `reason` beside it. The task saves that reason, and the reviewer's handoff and the PR's report show it.
- **Locally, before the PR**: `flow.sh` hands the work to the reviewer through `review.sh`, and the reviewer changes nothing.
  - At S3, it hands over a risky task's design.
  - At S7, it hands over the committed candidate: a visual candidate's code before its captures, and its captures after.
  - [The stages](#the-stages) has what each review reads and decides, under "S3" and "S7".
- **What a finding needs**:
  - Critical, High and Medium findings are fixed, unless the developer rejects or accepts them.
  - Low findings can wait, and the PR's report lists them.
  - A design review's findings block nothing. The agent revises the design by them before it builds it, and the code review reports as a code finding what the candidate still has of one.
  - The agent fixes what needs a fix without waiting for the developer ("A fix's route" in [The reviews and their findings](#the-reviews-and-their-findings)). A fix that changes what a screen shows gets new captures.
  - The agent asks the developer before it leaves a finding unfixed.
  - The agent asks them too before a fix that is a choice between behaviours of the product, whatever the finding's severity. The reviewer puts such a choice in its questions.
  - The developer rejects a finding that's wrong, and accepts one that's right but not fixed here, such as one that belongs to another ticket. Either decision takes a finding of any severity, of either review.
  - The PR's report lists a finding they decided with their reason, and the run's review offers an accepted one to log as a ticket.
- **Two rounds at most**: the agents run two rounds of fixes on their own. If the third review still has findings that need action, the agent stops and shows the developer what's left ("Two rounds of fixes" in [The reviews and their findings](#the-reviews-and-their-findings)).
- **The developer's review (S9)**: the developer reviews the PR, its screenshots and its review report together. A change they ask for goes back through the checks, without the reviewer when it's exactly what they asked ("The developer's change at S9" in [The reviews and their findings](#the-reviews-and-their-findings)).
- **A colleague's PR** is the flow's other flow, which runs no reviewer: the session reads it, and the developer picks what is posted (see [Reviewing a peer's PR](#reviewing-a-peers-pr)).
- **A review command**: reviews run on the developer's computer, as every agent does (see [Parallel agents](#parallel-agents)), and what reviews as a family's model is each computer's.
  - **The built-in adapters**: `claude -p` reviews as a `claude` model, and `codex exec` as a `gpt` one.
    - Each runs with only read access and no MCP server.
    - `claude -p` runs without the developer's own settings, skills or commands.
    - `codex exec` runs with Codex's hooks off. Its read-only sandbox leaves it none of the moves the agents' hook guards (see [Guardrails](#guardrails)), so a denial would only take a check from the reviewer and go on the session's run log as its own.
  - **`DEV_FLOW_REVIEW_<FAMILY>=<command>`**, in the main checkout's `.dev/.env`, gives the review command of a family another CLI runs. The family's name is in capitals.
    - `claude` and `codex` name the adapters.
    - Any other command is a project's script, run as a step is: with `bash -c`, from the worktree's root, with stdin closed.
    - The script's program is the command's first word as bash reads it: a name on PATH, or a path from the worktree's root, `/` or `~/`. The start checks that it runs.
  - **What a script gets**, each in a variable of its environment:
    - `DEV_FLOW_REVIEW_PROMPT`, `DEV_FLOW_REVIEW_MODEL` and `DEV_FLOW_REVIEW_EFFORT`: the review, and the model and effort to run it on;
    - `DEV_FLOW_REVIEW_SCHEMA`: a file with the answer's JSON schema;
    - `DEV_FLOW_REVIEW_RESULT`: the file it writes its answer to, one JSON object in the schema's shape;
    - `DEV_FLOW_REVIEW_SESSION`: the session to continue, empty on a review's first run.
  - **What a script does**:
    - It exits 0 once it answered.
    - It may print `session: <id>` on a line of its own, to name the session a later run continues. With none, each recheck is a new review.
    - Keeping its model to read access, off any MCP server and on the model it's given is the script's job.
    - Its answer is checked as the adapters' are: by its exit status, its shape, and the worktree, design and candidate unchanged.
  - **Which command a task uses**: a task keeps the review command it started with, and `task.sh switch` reads it again with the reviewer.
    - The checklist's header and the PR's report name it after the reviewer, as "through `codex`", so a line of `.dev/.env` shows on both.
    - The checklist's line of a stage's review names the command that ran it, as "review 2, through codex". A switch since leaves that line as it was.
  - **A clean environment**: every review command, an adapter's or a script's, runs with only these variables:
    - `HOME`, `PATH`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR` and `LANG`;
    - `CLAUDE_CONFIG_DIR` and `CODEX_HOME`, the config folders claude and codex sign in under, so a reviewer signs in to the session's accounts;
    - each variable the main checkout's `.dev/.env` names in `DEV_FLOW_REVIEWER_ENV`, separated by spaces or commas, such as a proxy's or a token's (`DEV_FLOW_REVIEWER_ENV="HTTPS_PROXY NO_PROXY"`). Each has its value in the session's shell, when the shell sets one, or the value a `NAME=value` gives it (`options.md`).
  - **The sign-in and the model**: `dev doctor` checks the reviewers' sign-in in that environment, and nothing of the model.
    - A ticket's start asks the reviewer for one word in that environment, by the same command a review runs, a script's included. A script gets that prompt and a one-field schema as it gets a review's.
    - So a model the account can't run stops the start, and not S7.
  - **The time limit**: a run that passes 30 minutes is stopped and recorded as failed, timed out, and the next `flow.sh` retries it. The limit is the review's, and that of Codex's MCP listing before it.

## Before opening a PR

The `opening-pr` skill has the full steps, which follow the task's stages:

1. Resolve a conflict with `origin/main` first (see [Trunk](#trunk)).
2. S4: implement the ticket with its tests, and commit it.
3. S5: `flow.sh` runs the config's checks on the commit: in an app, `./Scripts/check.sh` (the size check included), `./Scripts/build.sh` (the only one that compiles the app and its extensions) and `./Scripts/test.sh` with every test (see [Gates](#gates)).
4. S6–S7: record the candidate, and fix what its code review finds (see [Reviews](#reviews)).
5. For a UI change, once its code review is answered, take its captures, with the `validate-ui` skill (see [Previews first](#previews-first)):
   - first its components, in their previews;
   - then what previews can't show, in the simulator, in a subagent, with the relevant flags on.

   Check them as [Vision and design](#vision-and-design) says, and record them with `task.sh captures`, for the UI review. Then fix what that review finds. S8, the final gate, follows.
6. Ask the developer anything still open, such as a decision the ticket didn't settle, and wait for the answer.
7. Open the PR with `publish.sh` without waiting to be asked, and present the captures' page it writes ("Publishing the candidate" in [The PR and the merge](#the-pr-and-the-merge)). Then [notify](#notifications) the developer that the PR is ready for review, and stop.

A change is visual when anything a screen shows changes, on every platform the app ships on, not only its layout or styling:

- a different flow, such as a sheet that no longer opens;
- a control changing state, such as a timer pausing;
- a value now filled in.

When unsure, treat the change as visual.

## The run's review

Every run of the flow ends with a short review of two things:

- how the flow itself went, so that what broke or needed a workaround is fixed where it lives;
- the knowledge the session lacked, so that a skill carries it to the next task.

The `run-review` skill has the steps.

- **A note at once.** The agent takes a note on the task with `task.sh note`, at any stage, the moment the flow breaks or needs a workaround, or it meets a skill gap. A skill gap is knowledge it lacked that a skill could carry.
  - A note taken at once isn't lost to a compaction or a resumed session.
  - The task records the anomalies by itself ("The run's record" in [The task](#the-task)).
- **The review before the merge's cleanup.** When the developer says the PR merged, the session's agent reviews the run before it runs `merged.sh`, which removes the worktree and the task's record with it.
  - The review reads the notes and anomalies for problems in dev-flow-work and in the project's own process. The `run-review` skill tells the two apart.
  - A gate that caught the task's own mistake is the flow working, not a finding about the flow. The knowledge the mistake lacked can still be a skill gap.
- **Skill gaps.** One occurrence in the run is enough to propose a gap.
  - A gap shows by any of four signals:
    - a correction of the developer's, in the chat or as a change asked for at S9, that a skill could have said beforehand;
    - a reviewer's finding that came from not knowing a convention of the project;
    - trial and error for something the project does routinely;
    - a skill that was stale, wrong, incomplete or not triggered.
  - The evidence of a gap is in three places:
    - the notes and the returns the developer asked for, which `task.sh run-review` lists;
    - the reviewer's findings, which `task.sh status` lists by id;
    - the task's state (`task.sh path`), which holds each finding's whole text.
  - A gap any project would hit is dev-flow-work's, as a generic skill's change or a new generic skill.
  - A gap about the project's own code or conventions is the project's, as an addition in its `.dev/skills/<skill>.md` or a skill of its own.
  - A gap in a skill neither owns, such as one installed on the computer from elsewhere, is answered by a skill or a note of the project's. The outside skill is never edited.
- **A question only with findings, gaps or a review's findings left unfixed.** With any of the three, the agent asks the developer which to log.
  - It asks one question whose options are the findings, the gaps and those left unfixed, the costliest first.
  - It asks in one call, with four options to a question and as many questions as they need.
  - Each one chosen becomes a ticket with `status: needs-triage`, with what happened and its evidence.
  - A gap's ticket also names the skill to change or add, and says in a few plain lines what it should say, with no drafted edit.
  - The ticket goes in the backlog that owns its fix: dev-flow-work's, the folder `config.sh frameworkVault` prints, or the project's.
  - On a computer that names no folder for dev-flow-work's notes, the project's backlog takes a dev-flow-work finding or gap, marked as dev-flow-work's. So it does in a clone whose `.dev/.env` gives the line an empty value (`options.md`).
  - One that an open ticket covers adds its evidence to that ticket's Comments instead.
  - No agent starts a `needs-triage` ticket. The developer triages it into `ready-for-agent`, alone or combined with others into one ticket, or drops it (the `writing-tickets` skill).
  - A run with none of the three asks nothing, and records what the review looked at.
- **Never a gate.** A run merged without a review is "not reviewed", with its notes and anomalies, and S10 completes either way ("Recording a merge" in [The PR and the merge](#the-pr-and-the-merge)). A developer who'd rather not answer skips it.
- **The findings left unfixed.** Beside the flow's findings and the skill gaps, the review's question also offers:
  - each finding the developer accepted, of any severity;
  - each Low that reached the merge unfixed, of the code's review or the design's.

  Those the developer picks become tickets of the project's backlog.

## Reviewing a peer's PR

The flow's second flow: the developer was asked to review a colleague's PR, and names it to a session. It runs no task, stage, timing or reviewer, and the colleague needn't use the flow (`reviewing-pr` skill).

- **The PR's worktree**: `./Scripts/peer-review.sh start <PR>` makes `.worktrees/pr-<PR>` in the main checkout, detached at the PR's head.
  - It fetches the PR's base and its head from origin, the head from `refs/pull/<PR>/head`, where GitHub keeps a fork's too.
  - It sets the worktree up as `wt.sh new` sets a ticket's up: the files the config syncs, its install and its generate, in a private layer too.
  - It makes no branch and starts no task. The session changes and pushes nothing there.
  - Run again, it brings the worktree to the PR's head as it is now, and sets it up again when the head moved. A worktree whose files changed stays where it is, and `start` says to put them back.
- **What the session reads**: the PR's description and conversation, the issue it links, the whole diff from where the PR left its base, and the code around each change, against the project's vision and standards.
- **A changed screen**: `start` matches the config's `ui.detect` against the PR's changes, as the candidate's gate does a ticket's, and prints the lines it matches.
  - With a match, the session builds the PR and checks each screen it changes in the simulator.
  - Its captures go in the main checkout's `.dev/peer-reviews/<PR>/captures/`, and stay on the developer's computer.
- **The developer picks**: the session shows each comment as it would read on GitHub, with its file and line.
  - Each is worded as the developer's own, and names no flow, model or finding's id.
  - Only the comments the developer picks are posted.
- **The post**: `./Scripts/peer-review.sh post <PR> --comments <file>` posts them as one review with the `COMMENT` event, under the developer's account, on the commit the worktree is at.
  - The file gives the review's own text, its comments, or both, each comment with its path, its line and its text.
  - It never approves and never requests changes, whether an option or the file asks: the verdict is the developer's.
  - It posts nothing when a text matches one of the config's `pr.attribution` patterns, and names the comment and the match, as `publish.sh` does for a PR's body.
  - With the config's `pr.noTrace`, it's the one way an agent's words reach a PR. Its `gh` call is the tool's own, as `publish.sh`'s is, and the hook goes on denying an agent's own comment or review (see [Guardrails](#guardrails)).
- **The record**: each review posted is kept in the main checkout's `.dev/peer-reviews/<PR>/`, which Git ignores, as `1.json`, `2.json` and so on, with its commit, its time, its URL and its comments. It outlives the worktree.
- **A recheck**: when the peer pushes again, `start` names the last review's record and the commits pushed since, or says the branch was rewritten.
  - The session reads only those commits, and tells the developer which comments they address.
  - A new comment is shown, picked and posted as the first ones were.
- **Once the PR is merged or closed**, the session removes the worktree, and the record stays.

## Releases

- **Releases come from `main`.** A release is a clean `main` commit tagged with its version.
  - A release runs no checklist: dev-flow-work has two flows, implementing a ticket and reviewing a peer's PR.
  - The Apple rules of an app's AGENTS.md block have the App Store's steps.
- **A hotfix** is a normal PR to `main`, followed by a patch release from `main`: there are no release branches.
- **The framework's releases** come at most once a month, with the month's batch of flow work before each.
  - In between, dev-flow-work fixes only a defect that stops a product task from reaching its PR with no workaround.
  - Its release gathers its PRs' changelog files, one per PR in `Changes/`, with `./Scripts/changes.sh release`, which names the version from their kinds.
  - Its version is its tag.
  - dev-flow-work's own work, its releases included, runs under none of the flow's restrictions. In its own checkout, the agents' hook, pre-commit and pre-push let everything through, and only the projects on the flow are held to them (dev-flow-work's `AGENTS.md` has the rules).

## Task progress

Every ticket works through the stages in `.dev/config.json`:

| Stage | What it is |
|---|---|
| S1 | Requirements and risk |
| S2–S3 | A design and its architecture review, for a risky task |
| S4 | Implementation |
| S5 | The local checks |
| S6 | The review candidate |
| S7 | The independent review, of a visual candidate's code and then of its captures |
| S8 | The final local gate |
| PR | The PR |
| S9 | The developer's review |
| S10 | The developer's merge |

Every `task.sh` command answers `--help`, which lists the risks.

### The task

- **Start and resume.** Once the worktree is ready, the session starts the task: `./Scripts/flow.sh start --model <id> [--effort <level>] <--ticket <note's path> | --no-ticket> [--context <file>]...`
  - It gives its exact model, and its effort when it can read it (see [Model and effort](#model-and-effort)).
  - The task keeps its ticket and each `--context` file, such as its spec, for every review and for `publish.sh`.
  - A review reads a copy once a file is gone from its path. For the ticket's note, the copy is the revision the task last recorded, kept whole with it. A take that's then refused doesn't replace that copy.
  - A `--context` file in the worktree that git neither tracks nor ignores is refused, since it would go into the PR.
  - The session shows the developer the checklist printed at the start, and after a run that moves the task on.
  - The session runs `flow.sh` again once the step it stopped at is done.
  - A resumed session, after a compaction or in a new conversation, runs `flow.sh` in the worktree and goes on from the saved checklist (`task.sh status`).
- **What the start refuses**, naming each fix, before it saves the session's model, effort, reviewer and the configuration HEAD commits:
  - **A `.dev/config.json` the gates can't read.** The start reads the config HEAD commits, whatever the worktree's edit of it says. It refuses:
    - a config that doesn't parse;
    - a config with no `steps.check`;
    - a step that's neither a command nor a skip with its reason;
    - checklist ids that aren't the gates' stages in order;
    - a `ui.detect`, a top-level `tests` or a risk's `detect` that doesn't compile.

    No task starts on such a config, its fix's included. So the start says to ask the developer to fix it on a branch of its own, which has no task and so passes the pre-push hook, and to merge it.
  - **For a ticket**, the start also refuses:
    - the main checkout, naming `wt.sh new`;
    - a note that isn't `ready-for-agent`;
    - a reviewer this computer has no working review command for;
    - a config with no `after-merge` step, which the task's merge would find once its worktree can take no fix;
    - a reviewer that can't answer, with exit 2.
  - **A reviewer that can't answer** is asked last, of a start nothing else refuses. The start asks the reviewer for one word through its review command, with the model and effort its reviews run on. It names the reviewer's own error, as for a model its account can't run, which only the developer can give it.
- **What the start warns of**, without refusing:
  - An edit of `.dev/config.json` that HEAD doesn't commit is warned of and left out, so no branch's edit gates its own task.
  - A committed edit applies to the tasks started after it. The stages' titles are the exception: a started task shows them from the config as it is now.
  - The start reports a missing Xcode preview bridge or gh `--attach`, so the session says which check stood in.
- **`task.sh start`** refuses, naming `flow.sh start`.
- **The task's state.** The task is the worktree's branch. Its state, `.dev/tasks/<task>.json`, is git-ignored, and `task.sh path` prints it.
- **What the start leaves to the session**, as rules of the AGENTS.md block that no script checks:
  - A ticket's task starts in a worktree `wt.sh new` made, on a branch named `<type>/<kebab-slug>`.
  - It starts at `origin/main`'s head, before any commit of its own (see [Worktrees](#worktrees) for a branch with commits).
  - It starts with the files the config syncs (the `sync-worktrees` skill).
  - It starts on the session's own exact model, of the family whose CLI runs it.
  - It starts from a ticket estimated before its start, with its `estimate:` in the note's frontmatter.
  - Where the agents use Xcode's MCP server, Xcode permitting the main checkout is the computer's one-time setup (see [Xcode](#xcode)).
- **`.dev/config.json`** holds the review settings: each family's reviewer (see [Reviews](#reviews)); the efforts each family takes; and the checklists' stages, each owned by the session, the reviewer or the developer. No stage names a model.
- **The checklist.** `task.sh status` shows each stage's status (pending, active, completed, skipped, blocked), who works it, and why one was skipped or blocked.
  - **`task.sh stage <id> <active|completed> [--reason <why>]`** moves one stage at a time, in order.
  - Only a routine classification skips S2–S3.
  - **`task.sh stage S7 skipped --reason <what they said>`** skips S7, and only on the developer's decision.
    - It's refused while a finding needs action, which nothing after a skip would answer.
    - It's refused while a visual candidate's captures aren't recorded, since the PR shows them.
  - S9's completion and S10 are `merged.sh`'s.
  - A stage is blocked only by a review's questions, never by hand.
  - **`task.sh back <id> --reason <why>`** returns to an earlier stage, and marks every later result invalidated.
- **`task.sh switch --model <id> [--effort <level>] --reason <why>`** records at once a mid-task change of the session's model or effort: the developer's own, or one after a usage limit they said to go on from.
  - The current and later stages run on the new settings, and the completed ones keep theirs.
  - The reviewer follows the new family.
  - A model given without `--effort` keeps the saved effort when its family takes it.
  - An effort the task started without is the session's own read, not a change: `flow.sh --effort <level>` records it, and ends no wait.
- **Waits on the developer.** `flow.sh` records a wait at each stop for the developer's answer, its stop on a model or effort the task didn't save included.
  - It records none when the stage is blocked or theirs, as S9–S10 are: that time counts as theirs already.
  - The command that records the answer ends the wait: `task.sh decide`, `answer`, `approve`, `switch` or `back`, the skip of S7, and a size approval, `pr-size.sh --up-to <count> --reason <what they said>`.
  - The wait of the stop on the settings ends too on a later run with the task's own model and effort, or with neither option: that's the answer that nothing changed.
  - A return the flow makes on its own, `flow.sh`'s after a late commit, ends no wait.
  - A question asked in the chat outside a `flow.sh` stop isn't counted as a wait.
- **`task.sh timings [--summary]`** replays where the time went, waits included. `publish.sh` puts the summary in the PR's report.
- **The run's record.** The task keeps what happened on the run, for the run's review.
  - **`task.sh note "<what happened>"`** records a breakage, a workaround or a skill gap the moment it happens, with its stage and time.
    - An empty note is refused.
    - A text that starts with a dash goes after `--`, which ends any `task.sh` command's options, as in POSIX tools: `task.sh note -- "--coverage was dropped at S6"`.
  - **`task.sh run-review`** lists the notes, oldest first, with the anomalies the task records itself:
    - checks, review runs and steps that didn't pass, a review run that never finished, as one killed, included;
    - returns to S4 that fixed no finding;
    - every return the developer asked for at S9, to S4, S5 or S6, marked as theirs;
    - the ticket's changes the task took, each with its diff, and its moves;
    - each gate escape: `--no-tests`, `--logic-unchanged`, a size approval, `--no-ui-reason`, a skip of S7;
    - the hook's denials in the worktree.
  - It also lists the findings the run leaves: each one the developer accepted, with their reason, and each Low left open, of the code's review or the design's.
  - **`task.sh run-review --logged <note>`**, once per ticket logged, records the review once. So does **`task.sh run-review --nothing-to-log --reason <what it looked at>`**.
    - A value without its own `--logged`, a note given twice and the task's own ticket are refused.

### The stages

- **S1: `task.sh classify <routine|design> [--risk <kind>]... --reason <why>`.** It completes S1, by whether the task has a risk from `.dev/config.json`.
  - A task with a risk is `design`: it needs a technical design and its architecture review. In an app, the risks are such as a SwiftData schema or migration change, the Kit layer rules, a shared service contract, or a substantial change across several Kits.
  - A routine task, such as a UI change or a fix on an established pattern, skips S2–S3.
  - Line count never decides.
  - **What S1 refuses**: a task can't be classified routine with a risk whose `detect` the changes show. S4 refuses a risk the classification left out.
    - Both refusals name, after the risk's title, what its detector found.
    - For a pattern, that's the line of the changes its match starts on, and the one it ends on when that's another. A changed path shows as it is, and a changed line shows after its file.
    - For `kits` and `lines`, it's each Kit past the number, with its count.
    - For `publicProtocols` and `publicAPI`, it's the file and the line of the protocol or the declaration changed.
    - Each refusal gives both ways on: classifying again, or taking the change out.
    - A file that moves reads as its old path deleted and its new one added, every line included.
  - **A risk's `detect`** is a pattern over the changed paths and Swift lines, or detectors, with an optional `"pattern"` beside them. Any of them shows the risk.
    - `{"kits": K, "lines": L}` shows it with over L added lines in the `Sources/` of each of at least K packages. Every file there counts, generated files and seed data included, but no test outside `Sources/`.
    - `{"publicProtocols": true}` shows it with a hunk inside a `public protocol` declaration, its attributes included.
    - `{"publicAPI": true}` shows it with a change within a public declaration's signature as the base has it, a public extension's member, a public enum's case, an attribute that attaches to one, or a case inserted into a public enum.
    - `publicAPI` leaves out a new declaration, and the entries of a typed stored property's list. An inferred type's value counts.
  - **`--logic-unchanged <kind>`** takes the place of `--risk` for a change on a risk's paths that keeps their logic, such as a formatter's pass. The task stays routine, and the reviewer checks the claim.
  - A Kit dependency the layer rules allow is routine: `kit-deps.sh` checks it at S5, and fails one the rules forbid.
  - **`task.sh classify --amend --reason <why>`**, while S4 is active, corrects the reason, and keeps the one it replaces. Changing the kind or the risks goes back to S1.
- **S2: `task.sh design <file>`** records each version of the design.
  - While S2 is active, it records the version S3 reviews.
  - Once S3 completed, and until S4 completes, it records each revision the session makes by that review's findings.
  - **The S2 checklist**: the design gives three things.
    - The isolation contract of each actor or `@MainActor` type: what it hides from synchronous callers, and what crosses its boundary.
    - The lifetime of every piece of state: who owns what outlives a view, and what a recreated view loses.
    - For each failure it injects, whether it matches the real one: a throw before or after the mutation, and what each leaves behind.
- **S3: `review.sh architecture`** reviews the version S2 recorded last, with the ticket and the decisions so far as `--context`.
  - Its answer is in the architecture review's schema: findings, each with its severity, location, evidence, expected behavior and remedy, and questions only the developer can answer.
  - **Its findings block nothing**: S3 completes on its answer, and S4 starts with them open.
    - The session revises the design by its Critical, High and Medium findings before it builds it, as `flow.sh`'s step at S4 says. It records each revision with `task.sh design <file>`.
    - A finding the developer rejects or accepts needs no revision: `task.sh decide <id> <accept|reject> --reason <what they said>`.
    - No review reads a revision. The code review's handoff gives the design's current version, the version its review read, and the findings the developer didn't decide.
    - The code review reports as a code finding one the candidate still has, which is the gate.
    - The checklist and the PR's report show the findings and the revisions.
  - **Its questions block S3** until `task.sh answer <review id> --reason <what they said>`, the only way to lift that block.
    - No other status is set over the questions, and a `task.sh back` past S3 waits for the answer too.
    - S3 then completes, with no recheck, and every later review's handoff lists the answer.
  - The design's findings keep their ids as the code's do ("Findings keep their ids" in [The reviews and their findings](#the-reviews-and-their-findings)).
    - A later review of the design follows a return to S2 for a code finding that changes the design.
    - That review is handed the open findings, and says of each whether the new version fixes it.
  - A design edited after its review sends nothing back. No stage after S3 reads the design's file, but S4 for a risk with an `approval`, whose approval is of the design's current version.
- **Where S2–S3 fit.** S1 starts from an approved ticket: a feature's grilling, plan, spec, breakdown and UX design all come before its tickets.
  - So S2 designs within the ticket.
  - A product ambiguity or a scope change found at S2 or S3 goes to the developer as the review's question.
  - The review replaces no approval. A risk the config gives an `approval`, as a schema change's, still needs the developer's approval of the design's current version: the one recorded last, whose file still says what was recorded.
  - **`task.sh approve <risk id> --reason <what the developer approved, and where>`** records that approval, under the id of the task's risk that gives it. It's needed before S4 starts, and again for a revision recorded since, before S4 completes.
  - A schema change lands in its own PR.
- **S4: `task.sh stage S4 completed [--no-tests --reason <why>]`** records the tree it completed on, untracked files included.
  - It reads the changes since the branch left `origin/main`, fetched first, as `pr-size.sh` does.
  - **What S4 refuses**:
    - a change to Swift outside tests, deletions included, with no test added or changed. A test is what the config's tests rule takes for one ("The tests rule" in [Size limit](#size-limit));
    - `--no-tests` when no such change needs it;
    - a risk the changes show that the classification left out ("What S1 refuses" above);
    - the config and the setup S5 refuses, so a fix doesn't wait for S5.
  - **`--no-tests --reason <why>`** says why a change to Swift needs no test. The reason is recorded with the files it covers, for the reviewer.
  - After a return to S4, its completion decides `--no-tests` again. `flow.sh`'s own return after a late commit is the exception: it keeps the reason while the commit leaves it true, and it keeps the developer's direction at S9.
  - Two rules stay the session's, which no script checks:
    - It works only in the worktree. An edit meant for the worktree lands in the main checkout when a call relies on the directory an earlier call left.
    - A schema change lands in its own PR (see [Schema changes](#schema-changes)).
  - At S5 and S6, any other tree goes through S4 again: `flow.sh` takes it there itself, and `task.sh stage S5 completed` and `task.sh candidate` refuse it.
- **S5: `task.sh check [<name>]...`** runs the checks under `steps.check`, or the ones named, on the commit the worktree holds. It records each result with its commit and log.
  - In an app, the checks are `check.sh`, `build.sh` and `test.sh`.
  - **What S5 refuses**:
    - uncommitted changes;
    - a `.dev/config.json` that doesn't parse, or whose `project.skills` isn't a list;
    - a `.dev/config.json` that a start would refuse, for a session of any of its families, so no ticket merges a config that refuses every later start;
    - a commit that doesn't hold what `dev install` writes, naming the files and `./Scripts/dev install`. A project's AGENTS.md block after a check was added is such a file, and in dev-flow-work's own checkout a shim after its command's summary changed.
  - A check that changes the sources doesn't pass: commit the change if it's right, and the new commit is checked.
  - One run at a time takes the worktree's lock, as `flow.sh` does. So a check run during a background `flow.sh` is refused, naming it.
  - S5 completes when every check passed on the commit whose tree S4 completed on.
- **S6: `task.sh candidate`** records the commit as the review candidate, with its base, diff and checks.
  - A visual candidate's captures follow its code review at S7, so a code finding's fix never takes them again.
  - **`task.sh candidate --no-ui --reason <why>`** records a candidate without UI: its reason says nothing a screen shows changed.
  - A candidate needs S4's tree, and every check passed on the commit.
  - **What S6 refuses**:
    - a branch that conflicts with `origin/main`, freshly fetched and merged in memory, naming the files. Merge or rebase, and check the new commit;
    - a branch whose fetch fails;
    - a candidate without UI whose changes match `ui.detect`, deleted lines included, outside `Scripts/` and `.dev/`.
  - **`--no-ui-reason <what keeps every screen the same>`** passes that last refusal, and also stands for the candidate's `--reason`.
  - Each escape is recorded on the candidate, for the reviewer to check.
- **Captures: `./Scripts/evidence.sh add <preview|simulator> <image>... --caption <text> [--sources <path>...]`** keeps captures, and is run right after taking them.
  - It keeps PNG, JPEG, GIF or WebP images, each with its caption, the tree it shows and the sources that render it (see [Previews first](#previews-first)).
  - Captures of uncommitted changes count for the commit that holds exactly those changes.
  - **`evidence.sh list [--candidate <commit>]`** marks each capture current or exploratory, and exits 1 when none is current. A capture is current when its tree is the candidate's, or its sources haven't changed since.
  - **`evidence.sh drop <id>... --reason <why>`** leaves captures out of every candidate's captures recorded later.
  - Each of these commands holds the task's lock from its read of the captures' record to its write, so captures kept at once each keep their entry.
  - The reviewer's handoff names the captures of the candidate's source that the session dropped, and those taken on an earlier source.
- **S7: `review.sh code [--context <file>]...`** reviews the last candidate, in a worktree with no change or later commit.
  - It reviews the candidate's diff, checks, captures and the ticket's acceptance criteria, judged as [Vision and design](#vision-and-design) says.
  - Its answer, in the code review's schema, gives the code and the UI/UX each its findings, and questions only the developer can answer.
  - Each of the two outcomes is one of four:
    - changes-required, for a Critical or High finding;
    - not-applicable, for UI/UX when no screen changed;
    - pending, for a visual candidate's UI/UX before its captures;
    - accepted, otherwise.
  - **A visual candidate is reviewed twice, its code before its captures.**
    - The first run reviews the diff, with its UI/UX pending.
    - The first run accounts only for the code's earlier findings. A UI/UX one waits for the run on the captures, with its fix's count.
    - `flow.sh` then stops for the session to take the captures and keep them with `evidence.sh add`. It stops once no finding of the code needs action, each fixed, rejected or accepted, and the review's questions are answered.
  - **`task.sh captures`** records the captures on the candidate. It takes the current captures of the candidate's source, kept by the session.
    - It's refused while a finding of the code needs action.
    - It's refused once a review judged the candidate's captures. A capture they lack goes with a new candidate: `task.sh back S6 --reason <why>`.
    - It's refused when no current capture shows the candidate.
    - A visual candidate takes a `preview` capture of each changed Swift file that declares a `#Preview`, its sources naming the file or its folder (see [Previews first](#previews-first)). No script checks this rule: the reviewer's handoff lists each such file no preview capture names.
  - **The UI review**: `flow.sh` then has the same review judge the captures, in the reviewer's session.
    - It's of the same candidate, and counts no round of fixes.
    - The review's record keeps the code run's outcome for the code, and the captures' run's for the UI/UX. The timings count each run apart.
    - A fix after it is a new candidate, whose code is reviewed again before its captures. The session takes again only the captures whose sources changed.
  - **What fails the review**: a malformed answer, a change to the worktree, or another candidate recorded during the review. A ticket note changed during it doesn't.
  - Questions block S7 until `task.sh answer`, a skip of S7 included.
  - S7 completes on a review of the current candidate with no question and no Critical or High finding open. A visual candidate's S7 completes on the review of its captures.
- **S8: `task.sh stage S8 completed`** passes only when all of these hold:
  - S7 completed on the last candidate, or the developer skipped it with the reason recorded;
  - the worktree still holds that commit;
  - every check's last run on that commit passed;
  - the candidate's diff and captures, those its UI review judged included, are still what was recorded;
  - no finding needs action.

  The reviewer's normal exit never passes S8: the findings do.

### The reviews and their findings

- **`./Scripts/review.sh <architecture|code> [--context <file>]... [--coverage <targeted|full> --reason <why>]`** has the task's reviewer review its design or its candidate, as `flow.sh` does at S3 and S7, and prints the answer.
  - It runs the reviewer the task's saved settings choose, not the shell's. `task.sh reviewer` prints that reviewer.
  - It refuses a shell another family's CLI runs.
  - The reviewer runs locally, with read access only, on the config's model and effort, through this computer's review command ("A review command" in [Reviews](#reviews)).
  - `--coverage <targeted|full> --reason <why>` gives the coverage a recheck run by hand needs.
  - The session keeps its own model and effort, and makes every fix.
  - **The handoff** is what the reviewer reads, in the worktree, with only what it judges by:
    - what it reviews;
    - the classification;
    - the developer's approvals, and their decisions on the findings;
    - each escape, with its reason as the session wrote it;
    - the ticket the task holds now, and each `--context` file, such as the spec, decisions and earlier findings.
  - The handoff is written with its copies of the context from one saved state of the task.
  - A worktree that changes while the review runs, by the reviewer or by the session's own edit, fails the review.
  - **Its exit codes**: 0 once the reviewer answered, which isn't a pass; 2 when it needs the developer; 130 when interrupted, a hangup included; and 1 on failure.
  - **`review.sh resume <review id>`** continues the reviewer's session, after an interruption or to recheck fixes. A review that never reached the model, as on an expired login, starts afresh. So does one whose review command changed.
- **Findings keep their ids** (F1, F2, …), a design review's and a code review's from one count.
  - `task.sh status` lists each finding as open, fixed, decided by the developer, or unfixed. Only a Low finding is listed as unfixed.
  - A finding the developer decided shows their decision and reason there and in the PR's report, as "Rejected by the developer: …" or "Accepted by the developer: …", whatever a later review answers of it. That review's note follows when it answers the finding fixed.
  - Every later review of the same kind lists the open findings in its handoff. An answer that doesn't say of each whether it's fixed fails.
  - A finding whose id names no open one is taken as new.
  - A new finding, as one listed again, takes only the fields its schema names.
  - An answer that says a finding is fixed and lists it again is refused, of one the developer decided too. An answer may otherwise list a decided finding again, or leave it out.
  - Each code finding says whether its fix changes the design.
  - A product ambiguity found at S2 or S3 is the review's question.
- **The developer's decisions** on findings, which [Reviews](#reviews) says are theirs, are recorded with `task.sh decide <id> <accept|reject> --reason <what they said>`.
  - `reject` is for a finding that's wrong.
  - `accept` is for a finding that's right but not fixed here, such as one that belongs to another ticket.
  - Either takes a finding of any severity, of either review.
  - The handoff and the PR's report show each decision.
  - A finding they decided needs no action here: at the fix's stop, the round cap, S7 and S8. A design finding they decided gets no revision.
  - No decision is taken once S10 is completed.
  - **`task.sh answer <review id> --reason <what they said>`** records the developer's answer to a review's questions.
    - A choice between remedies that differ in what the product does is among the reviewer's questions, of a design finding as of a code one.
    - Every later review's handoff gives the answer to the reviewer, who judges the fix by it.
  - **A decided finding on a recheck**: when a recheck lists it again, of either review, it keeps the expected behaviour and the remedy the developer read. Its location and evidence follow the recheck.
    - The handoff gives the reviewer the expected behaviour and the remedy the finding keeps.
    - The handoff tells the reviewer to report what more it asks of the finding as a new finding, which gets its own decision.
    - A finding whose severity changes on a recheck loses its decision, and takes the recheck's text.
- **A fix's route.** `task.sh back S4 --reason <why> [--fix <id>]...` starts the fix of every finding that needs action, and of the Low ones named with `--fix`.
  - The fix goes through S5 and S6 to a new candidate, which is rechecked in the reviewer's session (`review.sh resume`) or afresh.
  - **A fix that changes the design** goes back to S2, unless the developer rejects or accepts the finding.
    - A routine task goes back to S1 instead: its `back S2` and `back S3` are refused.
    - A routine task can't be classified routine again while the finding is open.
  - **The recheck's coverage** is targeted or full.
    - A targeted recheck covers the earlier findings, and the changes since the last reviewed candidate.
    - The recheck is targeted when the files other than tests changed since that candidate, if any, are only files the findings name. A location that names several files names each of them.
    - The recheck is full otherwise.
    - What a merge of `origin/main` brought isn't the fix.
  - **`flow.sh --coverage <targeted|full> --reason <why>`** says otherwise, on any run before the recheck, which goes on as a run without it does. A `--reason` without `--coverage` is refused.
    - The task keeps a coverage given until a recheck's run takes it.
    - A first review takes none, and its handoff says so.
    - A run that fails keeps the coverage for its retry.
    - The run that keeps a coverage says so, the checklist shows it, and `task.sh back` names one the task still holds.
  - **A fix after a PR review the developer asked for**, such as another agent's, is the session's reading of its findings, not a change they dictated. It takes `task.sh back S4 --reason <why>` and a `targeted` recheck.
- **The developer's change at S9.** A change the developer asks for on the PR, exactly as asked, goes back with `task.sh back S4 --by developer --reason <what they said>`, or to S5 or S6.
  - For a change they ask for in the PR's comments, the reason is what they said in the chat, such as "Address my PR comments". The comments are the fix's context.
  - It needs a PR, and fixes no finding.
  - It runs the checks, gets new captures if it changes what a screen shows, and passes S7 without a review or a round.
  - A change that goes further than what they asked takes `task.sh back S4 --reason <why>` and a `targeted` recheck.
  - **What the PR's report says of it**: that the candidate passed S7 without a review, with:
    - the words of each return they asked for since the candidate last reviewed, a skip of S7 after one included;
    - that review and its outcomes;
    - the commits no reviewer read. When no review ran on the task, that's the whole branch. For a candidate recorded again on the commit reviewed, it's that candidate as recorded, its captures included.
  - **When it's taken**:
    - once S7 passed the candidate;
    - while a direction is pending, whose words a second request joins. A second request at the stage the first returned to is taken as well, and moves no stage;
    - on a candidate they directed, until the session's own return to S7 hands that candidate to the reviewer.
  - **When it's refused**: while a return of the session's own waits for its review, since the session's change would pass S7 with theirs.
    - The developer's change then goes in the candidate under way, which the reviewer reads.
    - The session returns for it with `task.sh back <id> --reason <why>` when a later stage has a result.
    - The session notes their words with `task.sh note`, for the run's review.
  - **What clears the direction**: every return but `flow.sh`'s own after a late commit, which keeps it.
    - The session's own return clears it. So that return is taken at the stage a directed return went to as well, and at S7 on a directed candidate S7 hasn't passed.
  - **After a later commit**, S7's and S8's refusals name `back S5 --by developer` beside `back S5 --reason`. S8's refusal of a changed diff or captures names `back S6 --by developer` beside `back S6 --reason`.
- **A return while the PR is open.** A return from a published candidate, `task.sh back` with or without `--by developer`, first marks the PR a draft on GitHub (`gh pr ready <number> --undo`).
  - GitHub doesn't merge a draft, so the PR can't merge at what the task went back from.
  - `publish.sh` marks the PR ready again with the next candidate.
  - **When GitHub doesn't mark the draft**, the return is refused and the task stays where it is. That's when GitHub is unreachable, the PR is closed, or the plan has no drafts. A merged PR's refusal names `merged.sh`.
  - A task already back, whose PR is a draft, calls nothing. Nor does a task that recorded no PR.
  - **What the draft doesn't catch**:
    - a PR the task never recorded. A first publish that opened the PR and couldn't save its record leaves one, until `publish.sh` runs again;
    - a draft the developer marks ready themselves. The agents' hook denies an agent's `gh pr ready`.
- **Two rounds of fixes.** Each candidate reviewed after the first is a round, and two rounds run without the developer.
  - A candidate on the commit the last review covered is no round.
  - A third review with a finding that needs action stops for the developer, with S7 still active. A visual candidate's UI review is included: it follows its code's before the stop.
  - At the stop, `review.sh` exits 2, and the next step is the developer's before any recheck.
  - `task.sh back` and `review.sh` refuse another round until the developer grants one, or decides the findings.
  - **`task.sh decide round --reason <what they said>`** grants a round. It never resets the count, and a fix takes the round.
  - `task.sh decide <id> reject` or `accept`, with its `--reason`, decides a finding.
  - The checklist counts each finding's unsuccessful fixes. A candidate recorded again on the commit a finding was last seen on is no fix of it.

### The PR and the merge

- **Publishing the candidate: `./Scripts/publish.sh --title <title> --body <file> [--screenshot <capture id>[#<alt text>]]...`** opens the PR of the candidate S8 passed, or updates the branch's PR.
  - A new PR needs `--title` and `--body`. An update needs neither.
  - Every later push goes through `publish.sh`.
  - It doesn't check the PR's title or body, whose rules the `opening-pr` skill gives.
  - **What it refuses, before it pushes anything**. It runs S8's gate again, then refuses:
    - a branch that conflicts with `origin/main`;
    - a size past the limit the developer hasn't approved;
    - a PR that merged, naming `merged.sh`, as a return does.
  - **The push** never goes over a commit the worktree hasn't taken in.
    - It first prunes origin's tracking refs whose branch is gone. So a branch with the name a merged PR's had, or one deleted on GitHub while its task went on, is pushed as the new branch it is.
    - After a push git refused, `flow.sh`'s next stop says so and names its remedy.
    - A commit the developer added on GitHub is pulled in.
    - A first push's refusal means an earlier PR's branch of that name. Its commits are never pulled in, and its removal is the developer's step.
    - A prune that failed is run again.
  - **The PR** it opens or updates is the repository's own, never a fork's of the same name.
    - An update keeps the PR's body, with the developer's edits on GitHub, unless `--body` replaces it.
    - It marks ready for review every PR it updates, whoever made it a draft, a return or the developer. A PR GitHub doesn't mark ready is published incomplete, for the next run to mark.
    - An update after the developer's review began returns the task to the PR stage.
    - In a clone with another remote beside `origin`, every `gh` call the flow makes names `origin`'s repository in `GH_REPO`.
  - **The lock**: it opens or updates the PR, marks it ready and records the publication under the task's lock, which a return holds too.
    - So a return and a publish at once run one after the other.
    - A return that came first leaves `publish.sh` refusing, with nothing opened or marked.
  - **A project's options** change what it opens and writes (`options.md`): `pr.draft` opens a draft that only the developer marks ready, `pr.report` keeps the "Local review" section off the PR, and `pr.attribution` refuses a body or a commit's message that a pattern matches.
  - **The body**:
    - It writes `pr-size.sh`'s count in the Size of a body it keeps. A body given with `--body` goes as written, so its Size is the session's to give.
    - It adds the "Local review" section before the body's closing attribution, and replaces it on each update.
    - It neutralizes the report's quotes of the review, so a reviewer's words put no HTML comment, Artifact link or agent mention on the PR.
  - **The "Local review" section** gives:
    - the candidate, its local checks and the timings;
    - the reasons that passed its gates, as the run's record gives them, a directed candidate's included;
    - the developer's decisions, in the session's account of what they said, each with its date: each design they approved, each answer to a review's questions, and each round of fixes they granted;
    - the review's outcomes, a visual candidate's code review's and UI review's each with its run;
    - each finding's fate: the code review's after its rounds, as the checklist counts them, and then the design review's, with the version it read and the revision since.
  - **Screenshots**: a visual candidate needs at least one `--screenshot` of its own captures.
    - gh 2.99.0 or later attaches each one, with its caption as alt text. They're never committed.
    - They're kept across updates of the same candidate.
    - A failed upload leaves the PR in place for a rerun, with the `--screenshot` options the upload's refusal names.
  - **The review material**: it then copies the task's ticket to `.dev/review/<PR number>/`, and writes there a visual candidate's captures' page (see [Review material](#review-material)).
    - The agent presents the page to the developer as an Artifact when it has the tool, or else opens it locally and gives its path.
    - The agent never puts the page on the PR.
- **Recording a merge.** `./Scripts/merged.sh` runs in the PR's worktree, once the developer says the PR merged. Only one runs at a time per repository.
  - **What it checks first**, changing nothing and naming every problem at once:
    - the PR merged on GitHub. It exits 2 otherwise, and 1 when gh couldn't read the PR's state;
    - the PR's merge commit is on `origin/main`;
    - every commit of the branch is in the PR's head, as itself or as GitHub's rebased copy, with nothing uncommitted;
    - it runs in a worktree, not the main checkout;
    - the ticket's task line is in the vault's backlog. It's the first line whose first link is the ticket's note, preferring the one with its title;
    - where the agents use Xcode's MCP server, the worktree's workspace is closed (`XcodeCloseWorkspace`). A status Xcode can't give warns.
  - **What it does then**:
    - It records S10, which completes S9, and says when the merge wasn't a squash.
    - It runs the after-merge step.
    - It prints the run's notes and anomalies.
    - It ticks the task line with the merge date, and sets the note's status to `done`.
    - It appends to the note's Comments the counted size against its `estimate:`, then the run's review, or "not reviewed" with the notes and anomalies.
    - It removes the worktree and the local branch.
    - It pulls the main checkout's `main`, when `main` is checked out there.
    - It runs the main checkout's `install.sh` when the pull leaves a project's checkout behind its thin package's pin ("When it installs" below).
    - It prints the reminder to ask the developer to run `/compact`.
  - **When it installs**: a project's main checkout is behind its thin package's pin, whichever PR's merge brought the pin in, when it has any of these:
    - no `.dev/framework` link;
    - a `.dev/framework` link to a folder that's gone, or that an earlier `DEV_FLOW_PATH` left;
    - a last resolve, or a pinned checkout, of another version than the pin;
    - no resolve to tell the version by.
  - **What it leaves with a warning**:
    - A main checkout it can't update is a warning that asks the developer, with the commands to run on their yes.
    - A branch git doesn't delete, after the worktree's removal, is left, and named. The pull and the install are done all the same, and `merged.sh` exits 1.
  - **A rerun** after a failed step finishes the rest without doing anything twice, S10 and the after-merge step included.

### The flow

- **Each `flow.sh` run** takes every step that needs no one, and stops at the turn of whoever is next: `./Scripts/flow.sh [--model <id>] [--effort <level>] [--context <file>]... [--coverage <targeted|full> --reason <why>]`
  - **What it does on its own**:
    - It activates the next stage.
    - It runs the checks that haven't passed on the commit.
    - It completes a stage whose gate passes.
    - It hands the design (S3) and the candidate (S7) to the reviewer, a visual candidate's code and then its captures. It continues the reviewer's session after a revision or a fix.
    - A review whose last two runs failed the same way, or whose last two answers were refused, starts afresh.
    - It never publishes, and never merges.
  - **A late commit**:
    - At S5 or S6, a commit that S4 didn't complete on takes the task back to S4, completed on the new commit, so the checks run on what the candidate will be.
    - At S7, a commit after the candidate is refused, naming `task.sh back S5`.
  - **Exit 0** is a stop at the session's turn: classifying, the design, implementing and committing, the candidate, its captures once its code review is answered, a fix, and publishing.
  - **Exit 2** is a stop at what only the developer decides: a reviewer's question, which blocks its stage, an approval, more rounds, and S9. The session asks in the chat before anything that depends on the answer.
  - **Exit 130** is an interrupted run, a hangup included. The next run resumes the review, and repeats no completed stage.
  - **Exit 1** is a failed check or review. The next run retries.
  - A run killed outright (SIGKILL) leaves its check or reviewer running, and the next run starts another beside it.
  - Each stop shows the next stage with who works it, and the checklist after a run that advanced the task.
  - **The saved model and effort**: every stage the session owns, and all it delegates, runs on the task's saved model and effort.
    - Another `--model` or `--effort` stops for the developer, with exit 2 and its wait recorded. The stop says how to end the wait.
    - An effort the task started without is recorded.
    - Claude Code's `CLAUDE_EFFORT` is the start's fallback only. A later run whose turn runs at another effort, as `ultrathink` raises one, warns, naming `task.sh switch`.
  - **The lock**: one run per task at a time. `review.sh` or `task.sh check` run on its own takes the same lock.
- **The ticket's note.** Every review reads the note at its path.
  - **When the note changes under a started task**, a change of the task's scope goes back to classify or design the task again: `task.sh back S1 --reason <what changed>`, or `back S2` once S3 has a result.
    - While S1 is active, `task.sh classify` takes the note, and no return is needed.
    - A classification or either return takes the note as it is, less its `## Comments`, with its diff.
    - A change that keeps the scope, such as a typo, needs nothing.
    - This is a rule of the AGENTS.md block that no script checks: `flow.sh` doesn't compare the note.
  - **`task.sh ticket --path <note>`** points the task at a note moved or renamed in the vault.
  - Every review lists the changes taken, with their diffs.
  - A review of a note gone from its path reads the copy the task kept, and warns.
- **The steps.** What differs between projects is how each builds, tests and cleans up. Those are the scripts the flow calls under `steps` in `.dev/config.json`, or, for each step but `check`, `Scripts/<step>.sh` by convention.
  - **`check`**, a non-empty list of `{name, command}`, runs at S5, and S8 reads its results.
  - **`idle`** runs in a ticket's worktree, never in the main checkout: once its candidate is recorded, once its captures are, and at each stop of `flow.sh` for the developer.
    - An app's `idle` is `./Scripts/simulators.sh shutdown`.
    - It's the one step no stage needs, and nothing waits on it. One that fails, or runs past two minutes, warns and is recorded as a failed step.
  - **`after-merge`** runs at S10.
  - Each step but `check` may be `{"skip": "<why>"}`.
  - A stage that needs a step the project neither gives nor skips refuses, naming the fix. A started task keeps its config's steps, so its fix is the convention script.
  - `dev doctor` checks that each step can run. It fails a project with no `after-merge` step, which every ticket's merge runs, and warns an app with no `idle`.
  - A key under `steps` that the flow doesn't call is read by nothing.
- **The tool.** Each `Scripts/<name>.sh` runs `dev <name>`, a command of `Scripts/Tool`, the project's thin package on dev-flow-work, pinned by exact version.
  - `Scripts/dev` builds the tool once per version of its sources, for every checkout.
  - dev-flow-work's Swift and bash suites are the commands' acceptance tests. A project's own commands are tested in its thin package: `swift test --package-path Scripts/Tool`.
  - `./Scripts/dev install` sets a checkout up on the pinned version, and `./Scripts/dev doctor` checks it.
  - `DEV_FLOW_PATH=<folder>` builds against a folder of dev-flow-work's sources, to try a change before it's tagged.
  - **Bumping dev-flow-work** takes a project three steps, in order:
    1. Read the Migration of each version past the pin, and run what one gives for before the bump. Read it in the `CHANGELOG.md` of dev-flow-work's repository, the one `Scripts/Tool/Package.swift` names, since `.dev/framework/CHANGELOG.md` ends at the pinned version until the pin moves.
    2. Change the pin in `Scripts/Tool/Package.swift` to the new tag.
    3. Run `./Scripts/dev install`, commit what it writes, and follow the rest of the Migration. S5 refuses a checkout behind its pin, naming install.
- **The skills and this document are dev-flow-work's.** `dev install` links them into the project through `.dev/framework`, so a change to one is a dev-flow-work PR.
  - A generic skill reads the project's values through `./Scripts/config.sh <key>` and `./Scripts/simulators.sh`.
  - It reads the project's specifics from `.dev/datasets.md` and `.dev/platforms.md`, which several skills share, and from `.dev/skills/<skill>.md`.
  - A skill only the project has, such as one for its architecture, stays its own: the generic skills assume no app's architecture.

## Guardrails

Hooks refuse the moves that damage `main` or get around the review, so none of these rules rests on an agent remembering it. They guard against an agent's mistakes, not an adversary: a bypass no agent ran isn't a defect.

- **The git hooks**, which `dev install` installs, guard `main` and a PR's branch.
  - **`pre-commit`** refuses a commit on `main` or `master`.
  - **`pre-merge-commit`** refuses a merge commit there.
  - **`pre-push`** refuses any push to `main` or `master`, which stops a cherry-pick or a revert made there. It also refuses a push `./Scripts/publish.sh` didn't make of a branch with a started task: publish sets `DEV_FLOW_PUBLISH` for its one push.
    - **A branch has a started task** when any worktree of the clone saves one for it, in `.dev/tasks/`. `flow.sh start` saves it.
    - A branch with none is off the flow, as when the developer says a ticket doesn't use it. Its push passes, with no size check, and so does its `gh pr create`.
    - **A known gap:** the agent runs `flow.sh start` because a written rule says so, and no script enforces it. When it skips the start, the branch looks like one off the flow, and the push and PR rules don't apply.
    - **How to close it:** have `wt.sh new` mark the branch as a ticket's right away. Add that only once a skipped start has let an unreviewed PR through in a real run.
  - Tags pass, and so does deleting another branch.
  - `--no-verify` is the developer's way around the hooks, for a commit or a push of their own.
  - **Where other hooks run**, `dev install` refuses, for the developer to move them, since the flow's hooks would stop them. It refuses:
    - a `core.hooksPath` that names another folder, worded as the project's own or, by its scope, this computer's;
    - an executable hook in `.git/hooks` that isn't one of git's samples.
  - **The tool the hooks run**: in every checkout, the git hooks run the main checkout's tool, built from `main`, as the agents' hook does.
    - So neither a branch's edits nor a build of its own that fails decides its own commits' guard.
    - A branch that bumps a project's pin is guarded by `main`'s version until it merges.
    - `wt.sh new` and `merged.sh` bring the main checkout to `origin/main`.
    - `dev doctor` warns of a main checkout that isn't there: behind it or with commits it lacks, off `main`, or with changes to the tool's sources no commit holds.
  - **Where the project sits**: git runs the hooks from the repository's top, so a project keeps `.dev/` and `Scripts/` there.
    - `dev install` and `dev doctor` refuse a project in a subfolder of its repository.
    - The hooks run the tool from the folder that holds the git folder. So both commands also refuse a repository whose git folder is apart from its checkout, as `git init --separate-git-dir` or a submodule leaves it.
- **The agents' hook** is `dev pre-tool-use`, which `dev install` writes for both CLIs.
  - For Claude Code, it's in `.claude/settings.json`, or a private layer's `.claude/settings.local.json`, and runs before each shell command and Monitor command.
  - For Codex, it's in `.codex/config.toml`, and runs before each shell command and patch. It lets a patch through.
  - In every checkout, both run the main checkout's tool, built from `main`. So neither a branch's edits nor a build of its own that fails decides its own session's guard.
  - A branch that bumps a project's pin guards with `main`'s version until it merges.
  - A Codex reviewer runs without the hook, in a read-only sandbox that makes none of these moves ("A review command" in [Reviews](#reviews)).
  - **What the hook denies**, with its reason for the agent:
    - `gh pr merge` and `gh pr review --approve`, which are the developer's;
    - `gh pr create` or `new` for a branch with a started task, which is `publish.sh`'s: the branch `--head` names, or else the one the command's folder is on;
    - `gh pr ready`, which is `publish.sh`'s too. It denies `gh pr ready --undo` too, since a draft is made by a task's return, from inside the tool;
    - a `gh api` call that merges, queues or approves a PR, or writes `main` or `master` ("A `gh api` call" below);
    - a `git push` whose refspec names `main` or `master` as its destination, as `origin main`, `HEAD:main`, `+main` and `:refs/heads/main` do, since a push to `main` is a merge. Any other push is the `pre-push` hook's to decide;
    - `--no-verify` on a commit, a merge, a pull or a push, or a commit's `-n` as a word of its own, which turns the git hooks off;
    - `core.hooksPath` set for a git command or by `git config`, which turns them off too;
    - an assignment of `DEV_FLOW_PUBLISH`, whether a command's, `env`'s or `export`'s. It's the marker `publish.sh` sets for its push, which the `pre-push` hook takes as `publish.sh`'s. So a PR's branch gets only the commits `publish.sh` pushes after the checks and the review.
  - **A `gh api` call** is denied when it's one of these:
    - a REST write to a merge's endpoint: `pulls/<n>/merge`, `merges` or `merge-upstream`;
    - a REST write to a review's endpoint with `event=APPROVE`;
    - a REST write to `git/refs/heads/main` or `master`;
    - a REST write to a file's `contents/` on the default branch, `main` or `master`;
    - a GraphQL mutation that merges, queues or approves.

    A REST write is a call with a method other than `GET`, or with a field or an input that makes gh send one. A field is read by its value, so a key such as `allow_merge_commit` names no merge, and a body's text names nothing.
  - **A project's `pr.noTrace`** has the hook deny an agent's comment, review, issue and any `gh api` write too (`options.md`). A peer's review still reaches its PR through `peer-review.sh post`, whose `gh` call is the tool's own.
  - **How the hook reads a command**: as the shell splits it, without running it, a line at a time whatever its line ending.
    - Quoted words stay whole, and a substitution's commands are read wherever it runs.
    - Single quotes and a quoted heredoc are literal. So a commit message, a review body or a heredoc that only names a move passes.
    - It takes `gh` and `git` as any word naming them, so a wrapper such as `env` or `sudo` doesn't hide them.
    - It passes a `gh` command's help: `--help` or `-h` right after the command.
  - **The run log**: each call the hook denies in a ticket's worktree goes on that task's run log, for the run's review.
    - A call is in a worktree by the folder it runs in, or by a path among its words.
- **Failing open.** A call the hook can't read runs, since a spelling no agent runs by mistake isn't a defect.
  - A call whose input the hook can't parse runs.
  - A move runs when grammar the hook doesn't read hides it: a variable (`X=gh; $X pr merge 1`), `eval`, a shell's `-c`, the words `xargs` reads from its input, or gh's options in an order other than the plain one.
  - The hook reads a `case` statement or ANSI-C quotes as plain words.
  - The guard fails open too when the main checkout's tool can't run:
    - When the tool can't build, the command runs, and the hook gives the agent the reason, to tell the developer. The reason is in the context both CLIs add from a hook's `additionalContext`.
    - When the tool can't start, or times out, the command runs too.
- **Codex's trust.** Codex runs a project's hook once each developer trusts it, with `/hooks`, and again after its entry changes. The rules live in the tool, so a version that changes them keeps the trust.
- **What stays a rule.** What the hook doesn't deny is the agent's to keep, as the AGENTS.md block and the skills say:
  - A request for changes is the developer's, and a peer's review is posted as comments, by `peer-review.sh post`.
  - Agents only run locally, so no `@claude` or `@codex` mention goes on GitHub, nor an Artifact's link.
  - A tag, a GitHub release, the repository's settings and a branch's removal are the developer's steps, asked first.
  - A simulator boots through `run.sh` or `./Scripts/simulators.sh boot`.
  - A simulator's rows come from the project's datasets or through the app, never from `sqlite3` on its store (`validate-ui` skill).
  - A task's records in `.dev/tasks/` change only through `task.sh` and the flow's scripts. They go with the worktree, which `merged.sh` removes once its PR merges.
  - The developer's commands in their own terminal don't go through the hook.

## Parallel agents

Agents only run locally, on the developer's computer: no project on the flow uses cloud sessions, agents in GitHub Actions, or `@codex` and `@claude` mentions on PRs.

### Model and effort

Each session works its ticket, and every subagent it starts, on the model and effort the developer selected: design, implementation, fixes and UI validation. No repository setting fixes an effort, and no stage switches either: only reviews run on the reviewer's model and effort, from `.dev/config.json`.

- Claude Code gives a Claude session's effort in `CLAUDE_EFFORT`, which a start reads when `--effort` isn't given.
- A Codex session reads its model and effort from its config.
- Never take them from a settings file, which can say something else.
- A session that can't read its effort starts without it, and records it once it can: `flow.sh --effort <level>`.
- A start refused for a level it read from `CLAUDE_EFFORT` says so, and takes `--effort`.
- Claude's Agent tool sets a subagent's effort only when told: leave `model` unset, which inherits the session's, and pass `effort` when you know it.

### Worktrees

Each task runs in its own worktree, `.worktrees/<branch-slug>`, one branch to a worktree.

- Agents never work in the main checkout, which stays on `main` for review and merging.
- A `validate-ui` subagent works in its session's worktree, so it builds and captures the ticket's changes as they are, uncommitted ones included.
- A peer's PR has a worktree of its own, `.worktrees/pr-<PR>`, detached at the PR's head, where the reviewing session changes nothing (see [Reviewing a peer's PR](#reviewing-a-peers-pr)).

**`./Scripts/wt.sh new <type>/<kebab-slug>`**, from any checkout, makes a ticket's worktree, in these steps:

1. It fetches `origin/main`.
2. It brings the main checkout to `origin/main`, as `merged.sh` does, since that checkout's tool guards the worktree.
3. It adds `.worktrees/<kebab-slug>` on the new branch.
4. It copies in the untracked files the config's `sync` lists, such as Config plists, `.env` files, seed data and media (the `sync-worktrees` skill). It never copies a file git tracks, or one newer in the worktree.
5. It runs the worktree's `install.sh`, on the worktree's own pin. It does so in every checkout, dev-flow-work's own included, and in a project the install links `.dev/framework`.
6. It runs the worktree's `generate.sh --auto`, when it has one.
7. It prints the worktree's path last.

A step that fails leaves the worktree, with the steps left as one command line. The vault's `.dev/.env` isn't copied: every worktree reads its main checkout's.

**`./Scripts/wt.sh`** alone picks a worktree, asks the session's name, and starts the session there with `claude --name <name>`.

- `DEV_FLOW_SESSION=<command>` in the main checkout's `.dev/.env` names this computer's CLI in its place, such as `codex`.
- That command runs with `bash -c`, with the name in `DEV_FLOW_SESSION_NAME`.

**A branch that already has commits**: no command adopts one. `wt.sh new` makes only a new branch, and a task starts on a HEAD with no commits of its own, a rule the start doesn't check. A branch with commits starts this way:

1. Rebase the branch: `git rebase origin/main`.
2. Set its worktree up as `wt.sh new` does: `./Scripts/sync-worktrees.sh <worktree>`, then `./Scripts/install.sh`, and `./Scripts/generate.sh --auto` when it has one.
3. `git reset origin/main`, which keeps the work uncommitted.
4. Start the task, and commit the work again at S4.

A worktree only behind `origin/main` catches up with `git merge --ff-only origin/main`.

### Xcode

- **Connecting**: for a ticket in an app with something to preview, the agent connects to Xcode and opens the worktree's workspace before anything else (see [Previews first](#previews-first)). A ticket whose criteria involve nothing on screen, such as a version bump, skips it.
- **The permitted folder**: Xcode serves a workspace only from a permitted folder. `sudo xcrun mcp-server allow-folder <main checkout> --always`, run once, covers every worktree under the main checkout.
  - When Xcode asks anyway, as on a new Mac or after its permissions are reset, the agent pushes a notification, and asks the developer to run that command, a computer's one-time setup.
  - The agent waits for it before `flow.sh start`, which doesn't check it.
  - `dev doctor` warns of a main checkout Xcode doesn't permit.
- **After a merge**: Xcode keeps each checkout's DerivedData, 5 to 7 GB, and a worktree's simulators, when the worktree is removed.
  - So the agent closes the worktree's workspace in Xcode before `merged.sh`, which refuses while it's open.
  - The after-merge step, `./Scripts/clean-derived.sh` in an app, deletes that worktree's DerivedData, and the build gate's (see [Gates](#gates)), with its lock.
  - It deletes the worktree's simulators too, with their locks: every one of its names, whether or not its runtime is still installed.
  - It deletes nothing else.

### Simulators

Each checkout has its own simulators, named after the app (`<name>`, which `./Scripts/config.sh name` prints), so two tickets checking UI at once never install over each other.

- A second clone of a package, such as a fork of dev-flow-work, gives its config its own `project.name`, or each clone's simulators would be the other's.
- An app's clone can't: its workspace is named after `project.name` too, and so are its product and its process, unless `project.appName` names them. So two clones of one app on a Mac share their simulators.

| Simulator | Main checkout | Worktree | Command |
|---|---|---|---|
| iPhone | "<name>" | "<name> <worktree folder>" | `simulators.sh phone`, `--udid` for `simctl` |
| iPad, for a check the criteria give it | "<name> iPad" | "<name> <worktree folder> iPad" | `simulators.sh ipad` |
| The iPad a criterion names | "<name> <the device>" | "<name> <worktree folder> <the device>" | `simulators.sh ipad --device "<iPad>"` |
| Watch, paired with the iPhone, for an app with a Watch app (`.dev/platforms.md`) | "<name> Watch" | "<name> <worktree folder> Watch" | `simulators.sh watch` |
| Tests | "<name> Tests" | "<name> <worktree folder> Tests" | `test.sh` |
| Watch UI tests, unpaired (`project.watchUITestScheme`) | "<test simulator> Watch" | "<test simulator> Watch" | `test.sh --ui` |

- **Creation**: each simulator is created on first use, under its name's lock, so two scripts' first uses at once make one.
  - It's created with the "<name>" simulator's device type and runtime. The iPad is created as an iPad Pro.
  - Without "<name>", it takes the first iPhone of the newest iOS runtime that has one, by its device type. The Watch is still "<name> Watch".
  - With no iPhone on the Mac, it takes the newest runtime's newest iPhone.
- **`--device "<iPad>"`**, on `simulators.sh ipad` and `boot --ipad`, gives the iPad a criterion names, such as "iPad Pro 11-inch". It's for a layout that must be checked on a size the newest iPad Pro doesn't have.
  - Its simulator is named after the device type simctl has for it, as "<name> iPad Pro 11-inch (M5) (16GB)".
  - It's made on the newest iOS runtime that has one. That's the iPad the runtime lists with the name given, whatever its case, or else its first with that name before a parenthesis, which holds its generation or its memory.
  - A name no runtime has is refused, with the iPads to name.
  - `shutdown` and `delete` take these simulators too: every simulator of the checkout whose name goes on from "iPad ".
- **`./Scripts/simulators.sh shutdown`** shuts down the checkout's booted simulators, its tests' too, every one of a name. It's an app's `idle` step ("The steps" in [The flow](#the-flow)).
  - They're shut down at once, each within 20 seconds. So one that won't shut down takes none of the others' time, and the step ends within its two minutes.
  - A check that resumes boots its simulator again with `run.sh`, which installs the app again, or with `./Scripts/simulators.sh boot`, never with `simctl boot`.
- **Booting**: a script that needs a simulator boots it at once, however many the Mac has booted. No script counts them, and none waits for another's.
  - `run.sh`, `test.sh` and `./Scripts/simulators.sh boot` boot a simulator that isn't booted. A simulator already booted, a device and the Mac boot nothing.
  - `simulators.sh boot` boots the checkout's iPhone, with `--ipad` its iPad, or with `--watch` the iPhone with its paired Watch.
  - Each boots under that simulator's own lock, so two scripts on one simulator boot it once: the second waits for the first's boot, and finds it booted.
  - A session never boots a simulator with `simctl boot`, a rule no hook checks. The scripts boot the checkout's own simulator, and wait until it finished booting.
- **Waiting for a boot**: `run.sh` installs the app, and `simulators.sh boot` returns, only once `xcrun simctl bootstatus` says the simulator finished booting.
  - They wait for it up to 3 minutes.
  - After a boot they made, they wait 5 s more, since an app installed in a cold boot's first seconds may never be registered for notifications.
  - The script that boots a simulator holds that simulator's lock through the margin, so another script on it waits.
  - A boot or an install that doesn't finish in its time fails the script, naming the call, and the session notes it on the task (`task.sh note`). That's how a Mac too loaded for its simulators shows in a run's review.
- **Keeping the Mac light**: a task's simulators are shut down while it isn't using them. `test.sh` shuts down the one it booted, and the `idle` step the checkout's others.
- **A preview's simulator** is Xcode's, which boots it itself: no script lists, counts or shuts one down.
- **Time limits on `simctl`**:
  - Every `simctl` listing the scripts read stops after 30 seconds.
  - Their `create`, `pair`, `install`, `uninstall`, `launch` and `delete`, with the shutdown before it, stop after 5 minutes.
  - A call stopped at its limit fails the script, naming the call.
  - A listing that fails or doesn't answer fails the script, naming it. It's never read as an empty one, which would make a second simulator of the checkout's name, or say none is booted.
  - `simulators.sh shutdown` and `delete` read their listing before they change anything.
  - An uninstall erases the app's data. So one that fails fails `run.sh`, unless `simctl listapps` lists the app gone.

## Gates

The gates run several times a PR, so they skip work the branch doesn't need.

- **`check.sh`** formats only the Swift files changed since the branch left `origin/main`, and runs Sourcery only for the Kits whose mocked protocols changed.
  - `check.sh --all` does a full pass. `check.sh` does one on its own when `mise.toml` or a formatter config changed.
  - Run `check.sh --all` once after updating Xcode, whose swift-format it uses.
  - It runs the process scripts' own tests when anything under `Scripts/` changed since the branch left `origin/main`, and on `--all`. Those are the bash suites in `Scripts/tests/` and the tool's Swift tests.
- **`test.sh`** runs on the checkout's own test simulator (see [Simulators](#simulators)), with none of xcodebuild's clones, and boots it itself.
  - It waits for another run on that simulator to end.
  - It shuts down the simulator it booted, an interrupted run's too.
- **`test.sh --kit <Kit>`** runs only that Kit's tests, the test scheme's `<Kit>Tests` target, for quick runs while iterating.
  - It still builds every test target, and a change in one Kit can break another Kit's tests.
  - So every push needs a full `test.sh` run first, review fixes included.
- **`test.sh --ui`** runs the app's UI tests, the scheme `project.uiTestScheme` names, the same way as `test.sh`.
  - It runs a failed test once more (`-retry-tests-on-failure`). A test that passes on its retry passes the run, which names it and notes it on the task (`task.sh note`). A test that fails twice fails the run.
  - A UI run fails when it can't read from its result bundle which tests needed their retry.
  - With `project.watchUITestScheme`, it then runs that scheme on the checkout's test Watch simulator, once the first run's simulator is shut down. It stops when that one is still booted.
  - `--only <test>`, `--simulator`, `--device` and `--mac` run the first scheme alone. `--ui --watch` runs the Watch's alone. `--skip <test>` goes to both.
  - `TEST_RUNNER_<NAME>` in its environment reaches the tests as `<NAME>`, so a project's script can set a pass's language, appearance or text size.
  - Without the keys, `--ui` refuses, and a plain `test.sh` runs the same.
  - `dev doctor` fails a key that names no scheme of the workspace.
- **A failing `test.sh`** ends with why each test failed: the test, then each expectation that failed or issue recorded. A test with arguments gives the argument each is of.
  - It reads them from the result bundle the run leaves in the checkout's DerivedData, where the log names it.
  - A UI run's bundle is in the gate's tests folder beside the gate's, which the run names.
- **`build.sh`** builds into a DerivedData folder of its own per checkout, the gate's.
  - It keeps that folder only while its last build passed, since an incremental build lists only the warnings of the files it recompiles.
  - Any warning fails it, so a passed build has none. A project with warnings of its own can set `build.warnings` in `.dev/config.json`: `"changed-and-new"` fails a build only on a warning in a file the branch changed or added, and `"none"` on no warning. A passed build can then have warnings, which it counts.
  - It starts from scratch when an earlier build ignored a warning that counts now, so an incremental build never hides one.
  - A worktree's first gate build is a full build. So is the one after a build that failed, on an error or a warning, or was interrupted.
  - A build for a destination other than the app's default goes into a gate folder of its own beside the gate's. So a device build that fails leaves the default destination's build verified.
  - The app's default destination is the simulator, or the Mac for a Mac-only app.
  - One build runs at a time per checkout.
- **`build.sh --configuration <name>`** builds another of the project's configurations, such as a Release build a criterion needs, into a DerivedData of its own beside the gate's.
  - So a build that fails there, on an error or a warning, leaves the gate's build verified, which `run.sh` installs and `--products` prints.
  - `clean.sh` and `clean-derived.sh` delete that DerivedData with the gate's.
- **`run.sh`** launches the app built last, the gate's or Xcode's.
  - **It refuses an app built before a source of the checkout changed**, before it boots anything. It names the file, both times and `build.sh`.
  - **A source** is any file git lists, tracked, or untracked and not ignored. A test isn't a source, nor is a Markdown file outside a `Sources` or `Resources` folder.
  - **A `build.sh` that passes clears the refusal**: it dates the gate's app at its end, even with nothing to rebuild.
    - A source dated ahead of the clock stays newer than every build until the clock passes it: `touch` it, then run `build.sh`.
    - A file that builds into no app, such as a lint config, costs one `build.sh`.
  - **What the check can't see**: a file deleted, one git ignores, one added after the build with an older date, as `mv` or `cp -p` leaves it, or one edited while a build that had read it still ran.
- **`build.sh --products`** refuses the gate's folder by `run.sh`'s rule, since `simctl install` from it is the other way to an install. Only a build of the default destination clears its refusal, not a `--configuration` or device build alone.

## Previews first

A UI change is checked in its SwiftUI previews before any simulator screenshots, and the simulator covers only what previews can't show.

- **How**: through Xcode's MCP server (`xcrun mcpbridge`) and its `RenderPreview` tool, which `dev install` gives both agents in a project whose `project.skills` lists `apple`: in `.mcp.json` for Claude, and in `.codex/config.toml` for Codex, which also allows the few calls a preview check makes without asking.
- **From the worktree**: the agent opens the worktree's workspace and passes its identifier to every call, or the previews would render the main checkout's sources. The `validate-ui` skill has the steps.
- **When**: during implementation, to check the work, and for the candidate's captures once its code review is answered (S7).
  - Both use the connection made at the ticket's start (see [Xcode](#xcode)), which a Claude subagent shares.
  - If Xcode or the simulator asks a subagent for something only the developer can give, the subagent stops and returns the request, and the session asks the developer.
  - Reviewers don't connect to Xcode: they judge the previews and screenshots they're given.
- **What previews cover**: components, the building blocks the project gives previews, as its `adding-preview` skill says when it has one.
  - Previews cover each variant the ticket names: an appearance, a text size, contrast, orientation or a shipped language.
  - Previews cover the Mac for an app that ships there, where they're the only check of the appearance the Mac isn't in.
  - A ticket names only the variants its change affects.
  - Previews also cover the states a preview defines.
- **What stays in the simulator**: whole screens, navigation and every interactive flow, screens that read a dataset's rows or need services, and the app's other platforms.
  - The simulator shows them in one appearance at the default text size.
  - It also shows a variant the ticket names that previews can't show.
- **When it's unavailable**: if the connection or a render fails, the agent says so, with the error, and says which simulator check stood in. A preview check that didn't run is never reported as passed.
- **What the developer sees**: once the PR is open, the visual change's captures, selected ones on the PR and all of them on the captures' page, where the developer approves the implemented UI (S9). Before the PR, the reviewer judges the same captures.
- **Captures**: the agent keeps those worth showing with `./Scripts/evidence.sh` ("Captures" in [The stages](#the-stages)), and only the reviewed candidate's count for its review.

## Test data

When the project has datasets, a simulator check's test data comes from them.

- **With datasets**: `.dev/datasets.md` says how a Dev build loads named rows in place, and lists the datasets. Each recipe's source documents its rows and their IDs.
  - When a check needs rows no recipe has, the same PR adds a recipe beside the others, or extends one, with fixed IDs and dates relative to the load. It lists the recipe in `.dev/datasets.md`.
  - The PR leaves no hand-made rows, whether typed into the app or set with sqlite3.
- **With no datasets yet**: a check's rows are typed in through the app on a fresh install, which `run.sh` makes. The check leaves none behind in a store the developer keeps.
  - The first ticket that needs rows no screen can enter adds the mechanism and the file (the `validate-ui` skill).
- A ticket whose check needs new rows names the recipe it adds or extends, which counts toward its estimate as every line does.
- A PR that adds a recipe can't use it for its before shots, since the base build doesn't have it. They load the closest dataset the base build has, and the review says which.

## Review material

When `publish.sh` opens or updates a PR, it leaves what the PR doesn't carry in the worktree's `.dev/review/<PR number>/`, which Git ignores. It's for the developer's review of the open PR, beside what GitHub shows:

- `ticket.md`: a copy of the ticket note, so the reviewer sees the acceptance criteria and the decisions in its comments. A chore has none: its `context/` holds the task's copies of its `--context` notes, which stand for its ticket.
- For a visual change, the captures' page (`index.html`), with each image a file of its own under `captures/` and its caption as label and alt text, so a model can read the page and open the images.

The folder goes away with the worktree after the merge.
