# The Mac

The `validate-ui` skill's steps for a check that reaches the Mac.

The terminal, the app the agent's shell runs in, needs three permissions only the developer gives, at the computer: Screen Recording for the screenshots, and Accessibility and Automation of System Events for clicks, keys and window sizes (Accessibility's switches are under Privacy & Security › Device Control and Data Access). At the start of a ticket whose check reaches the Mac, run `./Scripts/dev doctor`, which warns of each one missing without asking for any, and ask the developer to allow them, recording the wait (AGENTS.md). A step without its permission waits on a prompt they may not see, and fails after two minutes (`osascript` error -1712): leave it out, and say so in the report.

```bash
./Scripts/dev build --mac
A=$(./Scripts/dev run --mac | sed -n 's/^.*App path: //p')   # opens the built app, and gives the bundle it opened
B=$(./Scripts/dev config devBundleID)   # the Dev build's bundle id, its Mac app's too
# The instance opened from that bundle, once it's up (0 before), since dev run leaves an older one running
P=$(osascript -l JavaScript -e "ObjC.import('AppKit'); var a = \$.NSRunningApplication.runningApplicationsWithBundleIdentifier('$B'), p = 0; for (var i = 0; i < a.count; i++) { if (a.objectAtIndex(i).bundleURL.path.stringByResolvingSymlinksInPath.js === \$('$A').stringByResolvingSymlinksInPath.js) { p = a.objectAtIndex(i).processIdentifier; } } p")
# Its front window, from the window server, which needs no permission
W=$(osascript -l JavaScript -e "ObjC.import('CoreGraphics'); ObjC.deepUnwrap(ObjC.castRefToObject(\$.CGWindowListCopyWindowInfo(\$.kCGWindowListOptionOnScreenOnly, 0))).find(function (w) { return w.kCGWindowOwnerPID === $P && w.kCGWindowLayer === 0; }).kCGWindowNumber")
screencapture -o -l "$W" <screenshots>/mac-<what>.png    # Screen Recording
# A narrow window, through System Events: Accessibility and Automation
osascript -e "tell application \"System Events\" to tell (first process whose unix id is $P) to set size of window 1 to {700, 600}"
```

Check the default window size, a narrow one, the sidebar collapsed where the screen has one, and the menus and keyboard shortcuts the change touches. A menu click (`click menu item …`) reaches the process the `tell` names, but a key goes to the frontmost app, which another session can change between two calls. So send each key in one call that brings the app to the front and checks it:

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

Check each key's result, such as the window's title, before the next, and send again a key that answered `NOT FRONT`. Keep the screenshots as the simulator's: `./Scripts/dev evidence add simulator <image>... --caption "<what it shows, on the Mac>" --sources <path>...`.

The app shows the Mac's own appearance: never switch the developer's whole Mac. On a Mac in dark, see the app in light, which shows what a preview can't, such as its accent color: `kill "$P"`, `open -n "$A" --args -NSRequiresAquaSystemAppearance YES`, after the app's other arguments, then find `P` and `W` again. On a Mac in light no argument gives dark (`-AppleInterfaceStyle Dark` doesn't, macOS 27.2): check dark in the previews rendered on the Mac, as the skill's Previews first says.
