# Permission prompts and Face ID

The `validate-ui` skill's steps for a simulator check that meets a permission prompt or Face ID. `$P` is the simulator's UDID, which `./Scripts/simulators.sh phone --udid` prints, and `<devBundleID>` is `./Scripts/config.sh devBundleID`.

## A permission

- **Grant it before the launch**, so no prompt shows: `xcrun simctl privacy "$P" grant <service> <devBundleID>`. The services are calendar, contacts, location, photos, media-library, microphone, motion, reminders and siri.
- **Notifications and Health have no grant.** Tap through their prompt at its button's hit point, and say so in the report.
- **To bring back Calendar's and Health's prompts**: `xcrun simctl privacy "$P" reset all <devBundleID>`.
- **To bring back the notifications prompt**, run these three in order. Without them, the app's first request is denied with no prompt.
  1. `xcrun simctl uninstall "$P" <devBundleID>`
  2. `./Scripts/simulators.sh shutdown`. The shutdown is the session's: a subagent returns this step to the session, and goes on once the session ran it.
  3. `./Scripts/run.sh`

## Face ID

- **Enroll a face**: `xcrun simctl spawn "$P" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1`, then `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit.enrollmentChanged`.
- **Pass the app's prompt**, while it shows: `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit_Sim.pearl.match`.
- **Fail the app's prompt**, while it shows: `xcrun simctl spawn "$P" notifyutil -p com.apple.BiometricKit_Sim.pearl.nomatch`. It fails with an alert the hierarchy lists.
