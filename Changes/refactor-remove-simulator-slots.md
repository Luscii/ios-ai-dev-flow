Kind: major

- Nothing limits the Mac's booted simulators any more. `run.sh`, `test.sh` and `simulators.sh boot` boot a simulator that isn't booted at once, whatever else is booted. The limit of one booted simulator for each 8 GB of memory is gone, with everything that served it: the wait for a free slot, its messages, its failure after 30 minutes, its fail-at-once inside an S5 check, the note a long wait left on the task, the lock that ordered every boot across the Mac, and the shutdown of a preview simulator idle for an hour. Parallel sessions boot one simulator per checkout, and the Mac's memory is the developer's to watch.
- `simulators.sh wait` is no command, and `simulators.sh boot --watch` boots the iPhone and its Watch on any Mac.
- `DEV_FLOW_SIMULATORS` in `~/.config/dev-flow/settings` is read by nothing.
- `test.sh` takes its simulator's boot lock for its listing and its boot, as `run.sh` and `simulators.sh boot` do, so two scripts given one simulator never both boot it, and the one that finds it booted doesn't shut it down. The lock across the Mac did that before.
- The agents' hook still denies a bare `simctl boot`, since the scripts boot the checkout's own simulator under its lock and wait until it finished booting. `DEV_FLOW_CHECK` is set in every S5 check's environment as before.
- Migration:
  - Remove `./Scripts/simulators.sh wait` from the project's own check scripts and its `steps.check`, where it has one: the command is refused as unknown.
  - A `DEV_FLOW_SIMULATORS` line left in `~/.config/dev-flow/settings` is ignored, and can be deleted.

## History

- **2026-11-17**: The limit on booted simulators is removed, with its waits, its lock and `simulators.sh wait`: the developer found it problematic, and accepted that nothing caps booted simulators. `DEV_FLOW_CHECK` stays, as a marker of its own that a project's scripts may read.
