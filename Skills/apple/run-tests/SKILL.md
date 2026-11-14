---
name: run-tests
description: Run the project's tests (an app's test scheme, or the checks a package configures), with recovery steps for stale workspace or mocks. Use when the developer says "run the tests", "do the tests pass", "test it", "make sure nothing broke", "run one Kit's tests", or after changes that need test verification.
---

# Running the Tests

The project's tests are among the checks `.dev/config.json` lists, which S5 runs on the candidate's commit: `./Scripts/config.sh checks` prints each one's `name` and `command`. Run the ones that test, as their `command` says: in an app, `./Scripts/test.sh`; in a package without the Apple commands, its own, such as `swift test` and a script of bash suites. The rest of this skill is for an app's `test.sh`, and the last section for any Swift Testing suite.

When `.dev/skills/run-tests.md` exists, read it too: the project's own additions to this skill, such as a suite that needs a step of its own.

## In an app

```bash
./Scripts/test.sh
```

Runs the test scheme, `./Scripts/config.sh testScheme`, on the checkout's own test simulator, "<name> Tests" in the main checkout and "<name> <worktree folder> Tests" in a worktree, which it creates on first use with the device type and runtime of the "<name>" simulator, `<name>` being the app's (`./Scripts/config.sh name`), or on the Mac for a Mac-only app. A run takes that one simulator, waits for another run on it to end, and shuts it down again when the run booted it. It boots it once the Mac has a free slot of its limit on booted simulators, which it waits for: when the wait names this checkout's own simulators among those that hold the slots, free them with `./Scripts/simulators.sh shutdown` once no check here is using them, and when it fails, after 30 minutes, note it on the task (`./Scripts/task.sh note`) and ask the developer. Tests never shut down "<name>", so the app and its data stay ready for screenshots. For one Kit's tests, or another target:

```bash
./Scripts/test.sh --kit <Kit>                # only that Kit's tests, under Tuist; repeat --kit for more Kits
./Scripts/test.sh --mac                      # on the Mac, with no simulator, when the app ships there
./Scripts/test.sh --simulator "<simulator>"  # specific simulator
./Scripts/test.sh --device                   # auto-detect connected device
./Scripts/test.sh --device 00001234-ABCDEF   # specific device by UUID
```

`--kit` is for runs while iterating. It still builds every test target, and a change in one Kit can break another Kit's tests, so run the full suite before every push.

### UI tests

When the config names a UI-test scheme (`./Scripts/config.sh uiTestScheme`), `--ui` runs it on the same test simulator, the same way, and the project's checks say where it runs, such as a check of its own after the tests:

```bash
./Scripts/test.sh --ui                                  # the UI tests, then the Watch's when the config names them
./Scripts/test.sh --ui --only <target>/<class>/<test>   # only that test (repeatable), the first scheme alone
./Scripts/test.sh --ui --skip <target>/<class>          # all but that (repeatable), given to both schemes
./Scripts/test.sh --ui --watch                          # only the Watch's UI tests
./Scripts/test.sh --ui --simulator "$(./Scripts/simulators.sh ipad)"   # the UI tests alone, on the checkout's iPad
```

- **A failed test runs once more.** One that passes on its retry passes the run, which prints "Passed only on its retry, so it may be flaky" with its name and notes it on the task, so the run's review lists it. Leave the note: the review is where a flaky test gets its fix. A test that fails twice fails the run, with each repetition's failure under "Why the tests failed".
- **The Watch's UI tests**, `./Scripts/config.sh watchUITestScheme`, run after the app's on the checkout's test Watch simulator, "<test simulator> Watch", created unpaired on first use. They start only once the first run's simulator is shut down: when the run stops because it's still booted, free it with `./Scripts/simulators.sh shutdown` once no check here is using it, then run `./Scripts/test.sh --ui --watch`, rather than the whole run again.
- **A run reads its own result bundle**, which the log names under "Test session results", and Xcode's Reports don't list. A passing run that can't read it fails, since it can't name the tests that needed their retry: run it again.
- **A pass's settings**: a variable `TEST_RUNNER_<NAME>` in the environment reaches the tests as `<NAME>`, as `xcodebuild` passes it, such as a pass's language, appearance or text size from a project's script.

### Test targets included

The test scheme's targets are the scheme's own. Under Tuist, `Project.swift` generates them from a list such as `allTestTargets`, which `--kit` reads, so treat that list as the source of truth; do not maintain a duplicate target list in this skill.

### If tests fail to launch

Under Tuist, the workspace may need regenerating:

```bash
./Scripts/generate.sh
./Scripts/test.sh
```

### If a mock is stale or missing

Regenerate mocks first:

```bash
./Scripts/sourcery.sh
./Scripts/test.sh
```

### Clean-state verification

An incremental test pass can hide stale generated files. Before declaring a broad test or refactor task complete, run the clean project gate, which deep-cleans this checkout only, never another worktree. Close the checkout's workspace in Xcode first (`XcodeCloseWorkspace`), since it deletes the checkout's DerivedData:

```bash
./Scripts/local-pipeline.sh
```

It cleans, regenerates the workspace when Tuist makes one, checks, builds, runs every test and analyzes, with the pinned toolchain.

### If a test fails

A failing run ends with "Why the tests failed:", then each failed test with its failure text, the expectation that failed or the issue recorded, which `test.sh` reads from the run's result bundle, since the log of a parallel run names the test and never why. It gives every failure of each test, and for a test with arguments, the argument each one is of, as `, with <argument>` after the test. Where each one was recorded is in the bundle the log names under "Test session results":

```bash
xcrun xcresulttool get test-results tests --path <the .xcresult the log names>
```

### If xcbeautify hides the compiler diagnostic

Filter a rerun to errors while preserving the test script's exit status:

```bash
set -o pipefail
./Scripts/test.sh 2>&1 | rg -C 3 '(\[x\]|error:|Testing failed|failures\)|Tests failed)'
```

Use this only for diagnosis, then rerun `./Scripts/test.sh` normally for final evidence.

## If a Swift Testing macro reports an unhandled throw

Some toolchains diagnose a throwing or `rethrows` collection operation inside `#expect` as `call can throw, but it is not marked with 'try'`. Evaluate the operation before the macro and assert the result:

```swift
let allArchived = items.allSatisfy(\.isArchived)
#expect(allArchived)

let persisted = try modelContext.fetchAll(Item.self)
#expect(persisted.count == 2)
```

Precomputing also prevents SwiftFormat from converting a closure back into a key-path expression inside `#expect`.
