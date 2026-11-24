# The iPad

The `validate-ui` skill's steps for a check the ticket's criteria give the iPad.

## Its simulator

This checkout's iPad is an iPad Pro, `./Scripts/simulators.sh ipad`, created on first use and deleted with the worktree.

- **Run the app on it**: `./Scripts/run.sh --simulator "$(./Scripts/simulators.sh ipad)"`.
- **To keep the app's data**, use the skill's install chain, in its "Run on the simulator", with these two lines in place of the iPhone's:
  ```bash
  ./Scripts/simulators.sh boot --ipad &&
    P=$(./Scripts/simulators.sh ipad --udid) &&
  ```
- **The iPad a criterion names**, such as an 11-inch one, takes the place of the iPad Pro. Add `--device "<iPad>"` to each of those commands, after `--udid` or `--ipad`:
  - `./Scripts/simulators.sh ipad --device "iPad Pro 11-inch"`
  - `./Scripts/simulators.sh ipad --udid --device "iPad Pro 11-inch"`
  - `./Scripts/simulators.sh boot --ipad --device "iPad Pro 11-inch"`
  - A name it refuses comes back with the iPads to name.

## Its compact width

An iPad's compact width is a narrow window. Drive it with the skill's DeviceInteraction commands, in its "Drive and inspect the app".

- **Narrow the window** by dragging its bottom-right handle with `mt`. The handle is about 14 pt inside the window's corner in the latest hierarchy.
- **On an iPad Pro 13-inch in portrait** (iPadOS 27.2):
  - `mt [1018 1362] 0.5 [800 1362] 0.6 [400 1362] 1.0 [400 1362] 0.4` gives 375 pt.
  - `mt [690 1362] 0.5 [850 1362] 0.6 [1031 1374] 1.0 [1031 1374] 0.4` restores the full size.
- **Relaunch the app at that width** to see what it opens on: `xcrun simctl launch --terminate-running-process "$P" "$(./Scripts/config.sh devBundleID)"`.
- **Restore the size after**: it holds, as the orientation does.
