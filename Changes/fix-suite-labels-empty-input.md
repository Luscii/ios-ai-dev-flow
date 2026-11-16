Kind: patch

- `suites.sh` gives every suite it runs nothing as its input, `/dev/null`, whatever its own is: each bash suite, the engine's build and the tool's Swift tests. A command in a suite that reads its input by mistake ends at once, where a run started from an agent's background shell, which leaves the input open, waited for good.
- Two cases of dev-flow's own `test-xcode-project.sh` assert again: `run.sh` fails with no install when `simctl listapps` fails after a failed uninstall, and stops an install that doesn't answer at its limit. Their labels ended their quotes at an apostrophe, so both were one call that checked nothing.
- Migration: none.

## History

- **2026-11-16**: after a run of `suites.sh` by hand waited 75 minutes on a suite whose mis-quoted label ran a command that reads its input, the developer decided that `suites.sh` gives every suite an empty input and gets no time limit ("Labels + closed input (Recommended)"): no S5 check has a limit, so it would be a cap only the suites have.
