# The Mac

The `validate-ui` skill's steps for a check that reaches the Mac.

## Permissions

The terminal, the app the agent's shell runs in, needs three permissions that only the developer gives, at the computer:

- Screen Recording, for the screenshots.
- Accessibility, for clicks, keys and window sizes. Its switches are under Privacy & Security › Device Control and Data Access.
- Automation of System Events, for clicks, keys and window sizes too.

At the start of a ticket whose check reaches the Mac:

1. Run `./Scripts/doctor.sh`, which warns of each permission missing without asking for any.
2. Ask the developer to allow the ones it names.

A step without its permission waits on a prompt the developer may not see, and fails after two minutes (`osascript` error -1712). Leave that step out, and say so in the report.

## Build, run and take screenshots

```bash
./Scripts/build.sh --mac
A=$(./Scripts/run.sh --mac | sed -n 's/^.*App path: //p')   # opens the built app, and gives the bundle it opened
B=$(./Scripts/config.sh devBundleID)   # the Dev build's bundle id, its Mac app's too
# The instance opened from that bundle, once it's up (0 before), since run.sh leaves an older one running
P=$(osascript -l JavaScript -e "ObjC.import('AppKit'); var a = \$.NSRunningApplication.runningApplicationsWithBundleIdentifier('$B'), p = 0; for (var i = 0; i < a.count; i++) { if (a.objectAtIndex(i).bundleURL.path.stringByResolvingSymlinksInPath.js === \$('$A').stringByResolvingSymlinksInPath.js) { p = a.objectAtIndex(i).processIdentifier; } } p")
# Its front window, from the window server, which needs no permission
W=$(osascript -l JavaScript -e "ObjC.import('CoreGraphics'); ObjC.deepUnwrap(ObjC.castRefToObject(\$.CGWindowListCopyWindowInfo(\$.kCGWindowListOptionOnScreenOnly, 0))).find(function (w) { return w.kCGWindowOwnerPID === $P && w.kCGWindowLayer === 0; }).kCGWindowNumber")
screencapture -o -l "$W" <screenshots>/mac-<what>.png    # Screen Recording
# A narrow window, when the ticket names one, through System Events: Accessibility and Automation
osascript -e "tell application \"System Events\" to tell (first process whose unix id is $P) to set size of window 1 to {700, 600}"
```

Keep the screenshots as the simulator's:

```bash
./Scripts/evidence.sh add simulator <image>... --caption "<what it shows, on the Mac>" --sources <path>...
```

## Menus and keys

- Check the menus and keyboard shortcuts the change touches, in the app's own window.
- Check each variant the ticket names that only the Mac shows, such as a narrow window or the sidebar collapsed.
- A menu click (`click menu item …`) reaches the process the `tell` names.
- A key goes to the frontmost app, which another session can change between two calls. So send each key in one call that brings the app to the front and checks it, as below.
- Check each key's result, such as the window's title, before the next key.
- Send again a key that answered `NOT FRONT`.

```bash
osascript -e "tell application \"System Events\"
  set frontmost of (first process whose unix id is $P) to true
  delay 0.6
  set f to first process whose frontmost is true
  if unix id of f is not $P then return \"NOT FRONT: \" & name of f
  key code 123 using command down   -- ⌘←
  return \"sent\"
end tell"
```

## Appearance

The app shows the Mac's own appearance, and the check takes that one. Never switch the developer's whole Mac.

- **When the ticket names light on a Mac in dark**, for what a preview can't show, such as the app's accent color:
  1. `kill "$P"`
  2. `open -n "$A" --args -NSRequiresAquaSystemAppearance YES`, with that argument after the app's other arguments.
  3. Find `P` and `W` again.
- **When the ticket names dark on a Mac in light**, no argument gives it (`-AppleInterfaceStyle Dark` doesn't, macOS 27.2). Check dark in the previews rendered on the Mac, as the skill's "Previews first" says.
