---
name: run-tests
description: Run the project's tests as its config's checks give them (an app's test.sh, a package's own), one Kit's or the UI tests, and get past a stale workspace, stale mocks or a failure. Use for "run the tests", "do the tests pass", "make sure nothing broke", "why did this test fail", or after a change that needs them. Seeing the app run is validate-ui's.
---

# Running the Tests

The tests are among the checks `.dev/config.json` lists, which S5 runs on the candidate's commit.

- `./Scripts/config.sh checks` prints each check's `name` and `command`. Run the ones that test as their `command` says.
- In an app, that is `./Scripts/test.sh`: "In an app" below.
- In a package without the Apple commands, it is the package's own, such as `swift test` and a script of bash suites.
- The last section is for any Swift Testing suite.
- When `.dev/skills/run-tests.md` exists, read it too: the project's own additions to this skill, such as a suite that needs a step of its own.

## In an app

```bash
./Scripts/test.sh                            # every test
./Scripts/test.sh --kit <Kit>                # only that Kit's tests, its <Kit>Tests target; repeat --kit for more Kits
./Scripts/test.sh --mac                      # on the Mac, with no simulator, when the app ships there
./Scripts/test.sh --simulator "<simulator>"  # on that simulator
./Scripts/test.sh --device [<UDID>]          # on a connected device, or that one, only when the developer asks (AGENTS.md)
```

- **Run every test before every push.** `--kit` is for runs while iterating: it still builds every test target, and a change in one Kit can break another's tests.
- **The scheme**: `test.sh` runs the test scheme, `./Scripts/config.sh testScheme`.
- **The test simulator**: a run takes the checkout's own, "<name> Tests", or "<name> <worktree folder> Tests" in a worktree, with `<name>` from `./Scripts/config.sh name`. A Mac-only app's tests run on the Mac.
  - It's created on first use, with the device type and runtime of the checkout's own iPhone, `./Scripts/simulators.sh phone`, which the run makes first when it's missing.
  - A run waits for another run on it to end, and boots it itself, at once.
  - A run shuts down only a simulator it booted. It leaves the checkout's own iPhone, with the app and its data, as it found it.
- **The flow's idle step shuts the checkout's own iPhone down**, with `./Scripts/simulators.sh shutdown`, when the candidate is recorded and at each of `flow.sh`'s stops for the developer. Boot it again for screenshots as the `validate-ui` skill says.

### UI tests

When the config names a UI-test scheme (`./Scripts/config.sh uiTestScheme`), `--ui` runs it on the same test simulator, the same way. The project's checks say where it runs, such as a check of its own after the tests.

```bash
./Scripts/test.sh --ui                                  # the UI tests, then the Watch's when the config names them
./Scripts/test.sh --ui --only <target>/<class>/<test>   # only that test (repeatable), the first scheme alone
./Scripts/test.sh --ui --skip <target>/<class>          # all but that (repeatable), given to both schemes
./Scripts/test.sh --ui --watch                          # only the Watch's UI tests
./Scripts/test.sh --ui --simulator "$(./Scripts/simulators.sh ipad)"   # the UI tests alone, on this checkout's iPad
```

- **A failed test runs once more.**
  - A test that passes on its retry passes the run. The run prints "Passed only on its retry, so it may be flaky" with its name, and notes it on the task for the run's review: leave the note.
  - A test that fails twice fails the run, with each repetition's failure under "Why the tests failed".
- **The Watch's UI tests**, `./Scripts/config.sh watchUITestScheme`, run after the app's, on the checkout's test Watch simulator, "<test simulator> Watch", once the first run's simulator is shut down.
  - When the run stops because that simulator is still booted, free it with `./Scripts/simulators.sh shutdown` once no check here is using it. Then run only `./Scripts/test.sh --ui --watch`.
- **A run reads its own result bundle**, which the log names under "Test session results". A passing run that can't read it fails: run it again.
- **A pass's settings**: a variable `TEST_RUNNER_<NAME>` in the environment reaches the tests as `<NAME>`, such as a pass's language, appearance or text size from a project's script.

### When something fails

- **Tests fail to launch**, under Tuist: run `./Scripts/generate.sh`, then `./Scripts/test.sh`.
- **A mock is stale or missing**: run `./Scripts/sourcery.sh`, then `./Scripts/test.sh`.
- **A test fails**: the run ends with "Why the tests failed:", then each failed test with every failure's text. A test with arguments has `, with <argument>` after the test.
  - Where each failure was recorded is in the bundle the log names under "Test session results": `xcrun xcresulttool get test-results tests --path <that .xcresult>`.
- **xcbeautify hides a compiler diagnostic**: filter a rerun to errors, keeping the script's exit status. That rerun is for diagnosis only: rerun `./Scripts/test.sh` plainly for the final evidence.
  ```bash
  set -o pipefail
  ./Scripts/test.sh 2>&1 | rg -C 3 '(\[x\]|error:|Testing failed|failures\)|Tests failed)'
  ```

### Clean-state verification

An incremental pass can hide stale generated files. Before calling a broad test or refactor task done, run the clean gate:

```bash
./Scripts/local-pipeline.sh
```

- Close the checkout's workspace in Xcode first (`XcodeCloseWorkspace`), since the gate deletes the checkout's DerivedData.
- It deep-cleans this checkout only.
- It cleans, regenerates a Tuist workspace, checks, builds, runs every test and analyzes, with the pinned toolchain.

## A Swift Testing macro reports an unhandled throw

Some toolchains diagnose a throwing or `rethrows` collection operation inside `#expect` as `call can throw, but it is not marked with 'try'`. Evaluate the call before the macro, then assert the result. That also keeps SwiftFormat from turning a closure there back into a key path.

```swift
let allArchived = items.allSatisfy(\.isArchived)
#expect(allArchived)

let decoded = try JSONDecoder().decode([Item].self, from: data)
#expect(decoded.count == 2)
```
