Kind: minor
- `analyze.sh --changed` runs SwiftLint's analyzer rules on the Swift files the branch changed since `origin/main`, after the same clean build, so a project can make the analyzer one of its checks in `steps.check`. A branch that changed no Swift file passes before any build. With no `origin/main`, or when `mise.toml` or `.swiftlint.yml` changed, it runs the full pass and says why. It misses an import orphaned in a file the branch doesn't touch, which `analyze.sh` with no option and `local-pipeline.sh` still find.
- Migration: none.
