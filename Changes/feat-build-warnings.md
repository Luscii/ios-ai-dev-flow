Kind: minor

- `build.warnings` says which warnings fail `build.sh`: `"all"`, the default, `"changed-and-new"`, only those in a file the branch changed or added since it left `origin/main`, or `"none"`. It's for a project that already has warnings of its own. `build.sh` counts the ones it ignores, and starts from scratch when an earlier build ignored one that counts now. An unknown value reads as `"all"`, and `doctor.sh` reports it.
- Migration: none.
