# The fork's options

This repository is a private fork of dev-flow. It adds the options below, for a project that shares its repository with people who don't use the flow. Each one is off when left out, so a project that sets none behaves as it does on upstream dev-flow.

The fork makes no releases and keeps no changelog of its own: a project pins it by commit, and this file is where its options are documented.

## In `.dev/.env`

The main checkout's `.dev/.env` is each clone's own file, which git ignores. It's read on every run.

### `DEV_FLOW_REVIEWER_ENV`: a reviewer's variables, by name or with a value

A review runs in a fresh environment. This line lists what it gets beyond the defaults, split by spaces or commas:

- `NAME` copies the variable's value from the session that runs the review, as upstream does.
- `NAME=value` gives the reviewer that value, whatever the session has. A leading `~/` reads from `HOME`.

```
DEV_FLOW_REVIEWER_ENV="CODEX_HOME=~/.codex-work CLAUDE_CONFIG_DIR=~/.claude-work"
```

With values, a review signs in with the same account whichever account the session started on. A value can't hold a space or a comma, since those split the entries.

### `DEV_FLOW_FRAMEWORK_VAULT`: where this clone logs dev-flow's own findings

The run's review logs dev-flow's findings in the folder this line names: a whole path, from `/` or `~/`.

```
DEV_FLOW_FRAMEWORK_VAULT=~/Notes/dev-flow-fork
```

It wins over the same line in `~/.config/dev-flow/settings`, which is used only when `.dev/.env` doesn't have the line at all. A line that is there but empty, or that isn't a whole path, names no folder, and the settings file still isn't used: the findings then go to the project's own backlog, as they do on a computer that names no folder.

## In `.dev/config.json`

`publish.sh`, `pr-size.sh`, the `pre-push` hook and `merged.sh` read these from the config a task started with, as every gate does, so an edit applies from the next task. The agents' hook reads `pr.noTrace` from the main checkout's config on every call.

| Key | Value | Left out |
|---|---|---|
| `size.command` | A shell command that prints the size's count | The built-in count |
| `pr.draft` | `true` | The PR opens as ready |
| `pr.title` | A regular expression | A title with a type prefix is refused |
| `pr.viewed` | `false` | The files the size leaves out are ticked as viewed |
| `pr.report` | `"local"` | The local review's report goes in the PR's body |
| `pr.attribution` | A list of regular expressions | Nothing is checked |
| `pr.noTrace` | `true` | The hook's rules are upstream's |

```json
"size": { "target": 400, "limit": 500, "command": "./Scripts/ci-size.sh" },
"pr": {
  "draft": true,
  "title": "^(feat|fix|chore)\\([a-z-]+\\): .+ \\([A-Z]+-[0-9]+\\)$",
  "viewed": false,
  "report": "local",
  "attribution": ["co-authored-by:", "generated with"],
  "noTrace": true
}
```

### `size.command`

The command gives the count that `pr-size.sh`, `publish.sh`, the `pre-push` hook and `merged.sh` use, in place of the built-in rules. It can count what they leave out, such as tests, to match a size check in CI.

- It runs with `bash -c` from the checkout's root.
- `DEV_FLOW_SIZE_COMMIT` is the commit to count, or empty for the whole working tree.
- `DEV_FLOW_SIZE_BASE` is what to count from: `origin/main`, or a merged PR's first parent.
- It prints the count and nothing else on its standard output. What it writes to its standard error shows in the terminal.
- When it exits with an error, or prints anything but a whole number, the size check fails. No count is guessed.

The target, the limit and the developer's `PR_SIZE_OVERRIDE` approval work on its count as they do on the built-in one. `size.target` and `size.limit` are still the config's.

The viewed ticks still follow the built-in rules. A project whose command counts other files turns them off with `pr.viewed`.

### `pr.draft`

`publish.sh` opens a new PR as a draft. Only the developer marks it ready, and an update never changes that.

### `pr.title`

A title must match the pattern, and the rule against a type prefix isn't applied, so a team's own format passes, such as `feat(scope): Subject (ABC-123)`. A title that ends with a period is still refused. The PR's own title is checked the same way on an update.

### `pr.viewed`

With `false`, `publish.sh` never runs `mark-viewed.sh`.

### `pr.report`

With `"local"`, the PR's body carries no local review report, and neither of its two markers.

- **On the PR**, `publish.sh` writes two sections of its own after the body's, each only when it has something to show:
  - `## Screenshots`: the captures chosen with `--screenshot`.
  - `## Follow-ups`: each finding that was neither fixed nor decided, with its place, what was found and its remedy. It names no reviewer, model, severity or finding number.
- **A PR template can't use those two headings**, since an update replaces what's under them.
- **For the developer's review**, the full report is in `.dev/review/<PR>/report.md` in the worktree. If it can't be written, `publish.sh` says so, and running it again writes it.
- **After the merge**, `merged.sh` puts the full report in the ticket's note, quoted under the merge's comment. It builds it from the task's record, so the note has it even when the file is missing.

### `pr.attribution`

`publish.sh` refuses to push when a pattern matches the outgoing body or the message of any commit the branch adds, ignoring case. It names the commit or the body, the pattern, and the text that matched. A pattern that isn't a regular expression is refused too, since it would check nothing.

### `pr.noTrace`

The agents' hook, for both families, also denies:

- `gh pr ready`, `gh pr comment`, `gh pr review` in any form, and `gh issue comment`.
- Any `gh api` call but a plain read: one with a method, a field or an input option, and every GraphQL call, reads included.

An agent reads a PR with `gh pr view` and plain `gh api` GETs. The option is the main checkout's: a worktree whose own config leaves it out or turns it off doesn't loosen it.
