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

Both scripts auto-detect the connected device. If auto-detection fails or multiple devices are connected, use the developer's iPhone explicitly:

```bash
./Scripts/build.sh --device 00008140-00025C662690801C
./Scripts/run.sh --device 00008140-00025C662690801C
```

- Configuration is `Dev-Debug`, bundle id `<bundleID>.dev`, scheme `<name> Dev`, with `<name>` and `<bundleID>` from `./Scripts/config.sh name` and `bundleID`.
- `run.sh --device` looks for the app in DerivedData's `iphoneos` build products — always build with `--device` first; a simulator build won't be found.
- `DEBUG=1` prefix for verbose output.

## Troubleshooting

- **Device not found**: it must be unlocked, trusted, and on the same network or plugged in. Check `xcrun devicectl list devices`.
- **Install fails with provisioning error**: open the workspace in Xcode once so automatic signing refreshes profiles, then retry.
- **Launch fails right after install**: the device may be prompting to trust the developer (Settings → General → VPN & Device Management).
