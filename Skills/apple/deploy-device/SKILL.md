---
name: deploy-device
description: Build, install and launch the app on the developer's real iPhone, only when they ask in their own words ("put it on my phone", "run it on the device", "install it on my iPhone"). Never on your own, after a build, or as validation, which is validate-ui's, in the simulator.
---

# Deploy to Real Device

Deploy only when the developer asked for it in this conversation: a simulator build or a test run is never a reason to.

When `.dev/skills/deploy-device.md` exists, read it too: the project's own additions to this skill, such as a capability the device needs turned on.

## Steps

```bash
./Scripts/build.sh --device    # build for iphoneos, generating the workspace when needed
./Scripts/run.sh --device      # install and launch through devicectl
```

- Both find the connected device.
- **When that fails, or several are connected**, pass the device's UDID to both: `./Scripts/build.sh --device <udid>`, then `./Scripts/run.sh --device <udid>`.
  - The UDID is the last of the device's line in `xcrun xctrace list devices`, which finds it whatever its name.
  - devicectl's identifier isn't one.
- `run.sh --device` installs the last `--device` build: a simulator build isn't found.

## Troubleshooting

`build.sh` ends a failed build with the kind of failure it was, and the lines above give `xcodebuild`'s reason.

- **Device not found**: it must be unlocked, trusted, and on the same network or plugged in. Check `xcrun devicectl list devices`.
- **The build waits for the device, then stops with "Developer Mode disabled"**: a device that never ran a development build has it off. The developer turns it on, on the device, in Settings › Privacy & Security.
- **The build stops with "requires a provisioning profile"**: with a team and no signing style set, Xcode takes the style as manual. Neither opening the workspace in Xcode nor `-allowProvisioningUpdates` fixes it.
  - Device builds need `CODE_SIGN_STYLE` set to `Automatic`, such as `"CODE_SIGN_STYLE[sdk=iphoneos*]": "Automatic"` in a Tuist project's `Project.swift`.
  - That's a change to the project, so ask the developer first.
- **The build stops because the device "isn't registered in your developer account"**: registering it changes the developer's Apple account, so ask them first. On their word:
  1. Take the `xcodebuild` line `DEBUG=1 ./Scripts/build.sh --device <udid>` prints.
  2. Run it once without its `-resultBundlePath` and `-derivedDataPath` and the path after each, and with `-allowProvisioningUpdates -allowProvisioningDeviceRegistration` added. Without those two paths, it never fills the folder `build.sh` checks for warnings.
  3. Build with `./Scripts/build.sh --device` again.
- **Install fails with a provisioning error**: with automatic signing, open the workspace in Xcode once so it refreshes the profiles, then retry.
- **Launch fails right after install**: the device may be asking to trust the developer (Settings › General › VPN & Device Management).
