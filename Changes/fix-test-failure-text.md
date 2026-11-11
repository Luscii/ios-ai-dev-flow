Kind: patch
- A failing `test.sh` says why each test failed. Before its last line it prints "Why the tests failed:", then each failed test with its failure text, the expectation that failed or the issue recorded, read from the result bundle the run left in the checkout's DerivedData. The log of a parallel run named the failed test and never why, so a session read each message from the bundle by hand with `xcrun xcresulttool`. It gives each test's first failure, as the bundle's summary does, and the `run-tests` skill names the command for the rest.
- The run's result bundle stays where xcodebuild's log names it, and a passing run reads none. A failing run with no test failure to list, such as one that didn't compile, prints none, and every failing run exits with xcodebuild's code, as before.
- Migration: none.

## History

- **2026-11-11**: a failing `test.sh` prints why each test failed, at the developer's triage ("Print the failures"), over a note in the `run-tests` skill alone. In a project's run, a session read each failure's message from the result bundle by hand five times in one run. `test.sh` reads the bundle xcodebuild keeps in the checkout's DerivedData, where `build.sh` gives its build a temporary bundle it deletes: xcodebuild writes a run's bundle only where `-resultBundlePath` says, so a deleted one would leave the log's "Test session results" naming nothing.
