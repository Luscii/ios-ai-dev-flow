---
name: deploy-device
description: Build, install, and launch the app on the developer's real iPhone. Use ONLY when the developer explicitly asks in their own words — "put it on my phone", "install it on my iPhone", "run it on the device", "deploy to my phone", "let me try it on real hardware". NEVER invoke proactively after code changes, as part of validation, or because a build succeeded — simulator work never escalates to device on its own.
---

# Deploy to Real Device

**Never deploy to the device unless the developer explicitly asked for it in this conversation.** Building for simulator or running tests is never a reason to also deploy.

When `.dev/skills/deploy-device.md` exists, read it too: the project's own additions to this skill, such as a capability the device needs turned on.

## Steps

```bash
./Scripts/build.sh --device    # build for iphoneos (auto-generates workspace if needed)
./Scripts/run.sh --device      # install + launch via devicectl
```

Both scripts auto-detect the connected device. If auto-detection fails or multiple devices are connected, pass the device's UDID, the last of its line in `xcrun xctrace list devices`, which finds it whatever its name. devicectl's identifier isn't one:

```bash
./Scripts/build.sh --device <udid>
./Scripts/run.sh --device <udid>
```

- The scheme, configuration and bundle id are the ones `./Scripts/config.sh scheme`, `configuration` and `devBundleID` print, as `build.sh` and `run.sh` use them.
- `run.sh --device` looks for the app in DerivedData's `iphoneos` build products — always build with `--device` first; a simulator build won't be found.
- `DEBUG=1` prefix for verbose output.

## Troubleshooting

`build.sh` ends a failed build with the kind of failure it was, and the lines above it give `xcodebuild`'s reason. A project's first build for a device can meet the three stops after the first one here.

- **Device not found**: it must be unlocked, trusted, and on the same network or plugged in. Check `xcrun devicectl list devices`.
- **The build waits for the device, then stops with "Developer Mode disabled"**: a device that never ran a development build has Developer Mode off. The developer turns it on, on the device, in Settings → Privacy & Security.
- **The build stops with "requires a provisioning profile"**: when the project sets a team and no signing style, Xcode takes the style as manual, and neither opening the workspace in Xcode nor `-allowProvisioningUpdates` fixes it. The project's build settings need `CODE_SIGN_STYLE` set to `Automatic` for device builds, such as `"CODE_SIGN_STYLE[sdk=iphoneos*]": "Automatic"` in a Tuist project's `Project.swift`. That's a change to the project, so ask the developer before making it.
- **The build stops because the device "isn't registered in your developer account"**: registering it changes the developer's Apple account, so ask them first. On their word, take the `xcodebuild` line `DEBUG=1 ./Scripts/build.sh --device <udid>` prints, and run it once without its `-resultBundlePath` and `-derivedDataPath` and the path after each, and with `-allowProvisioningUpdates -allowProvisioningDeviceRegistration` added. Without `-derivedDataPath` it builds outside the folder `build.sh` checks for warnings, which a build of yours must never fill. Then build with `build.sh --device` again.
- **Install fails with provisioning error**: with automatic signing, open the workspace in Xcode once so it refreshes the profiles, then retry.
- **Launch fails right after install**: the device may be prompting to trust the developer (Settings → General → VPN & Device Management).
