# Protectionless

A Mac app with one job: hide the **System & App Protection Override** icon that macOS 27.3 puts in the menu bar.
It is a direct download from [beard.fm/app/protectionless](https://beard.fm/app/protectionless/), updated by Sparkle.

## How it works

There are two methods. The first removes the icon, and needs access to two of macOS's settings files. The second covers it,
and needs System & App Protection Override. Either works alone. With both, the cover hides the icon until it is gone.

### Switching it off

- `OverrideSettings` adds every app in macOS's record of override use (`DisplayInUseState`) to the list of apps whose Live
  Activity is hidden, in `com.apple.universalaccess`. That removes the pill, and what a MacBook shows around its camera.
- macOS then shows a plain symbol instead. Two settings turn that off: `AXVisualSupportAgent`'s own
  `NSStatusItem VisibleCC Item-0`, and `isAllowed` in Control Center's `trackedApplications`. If the symbol stays,
  `OverrideSettings.nudge()` allows it and takes that back, since the menu bar only acts on seeing the change.
- `IconSwitch` asks for the two files with an Open panel each, so there is no need for Full Disk Access. It checks every
  two seconds for new apps, and nudges the menu bar when the symbol is there. If it can't look at the menu bar, it does so
  after a login, waking up, or a newly hidden app.
- The original values are saved first. Turning off **Hide the icon** or quitting puts them back. Logging out and updating don't.

The method comes from [Disbar](https://github.com/stuible/disbar) by stuible (MIT), which credits u/JBMLHHT and @itspdfu for
the menu bar setting, and [NoLive](https://github.com/syscl/NoLive) by syscl for access to single files. The code here is our own.

### Covering it

- `IconFinder` asks the Accessibility API where the icon is. macOS shows it in one of three forms:
  a Live Activity pill among the menu bar items, hosted by `MenuBarAgent`; on a MacBook with a Dynamic Island, the same
  activity around the camera, in `MenuBarAgent`'s `ax-center-hud-window`; or, with the Live Activity turned off, a plain
  stack symbol that is a status item of `AXVisualSupportAgent`.
- With more than one display, each menu bar has its own copy. The lists of menu bar items only give positions on the active
  display, so `IconFinder` goes through `MenuBarAgent`'s windows, one for each display's bar. Up to 1.0.4 it didn't, and the
  icon stayed visible, dimmed, on the inactive displays.
- The plain symbol is recognized by its accessibility label, which the agent gives in the Mac's own language. A plain
  lookup in the agent's bundle answers in a language Protectionless has, which is only English, so `IconFinder` loads
  the label from every language the agent has. Up to 1.0.5 it didn't, and the symbol stayed visible on Macs set to
  another language.
- `CoverWindow` puts a window over it. The macOS 27 menu bar is see-through, so no fixed colour would match. The window
  server takes a stretch of empty bar from before all the icons, as wide as the spot, and blends its ends into mirrored
  copies of the bar right beside the icon.
- The island can't be covered. macOS draws it over every window, including one at the maximum level in a space with the
  highest absolute level (tried in 1.0.3; a replica made of ordinary windows passes, the real thing doesn't). Only
  the first method removes it.
- `Hider` looks for the icon five times a second, moves the cover with it, and takes it away when the icon or the menu
  bar goes (full screen, auto-hide).

No app's permissions change. The app has no menu bar icon: opening it shows its
window, and started at login it stays out of sight.

`CoverWindow` uses `CABackdropLayer`, the private layer behind `NSVisualEffectView`. It is checked before use and falls
back to a blur, but test it on each macOS update. It also rules out the Mac App Store.

### Test covers with a screen recording, never a screenshot

When only the icon changes, the window server redraws just that area, and copies of other areas then show what is under
the cover: the icon. Screenshots redraw everything, so they look right even when the display doesn't. 1.0 and 1.0.1
shipped broken because of this. `redrawAll` in `CoverWindow` is the fix. Check with `screencapture -v -V 4 -R<rect> out.mov`
while the icon keeps changing.

## Known limits

- Reading the menu bar counts as controlling the Mac, so with System & App Protection Override, Protectionless itself is one
  of the apps the icon lists.
- After a force quit, macOS's settings stay changed until the app is opened again and quit normally, or **Hide the icon** is
  turned off. So don't delete the app before quitting it.
- A sharp line in the wallpaper right behind the icon gets a visible break.

## Building

```
xcodebuild -project Protectionless.xcodeproj -scheme Protectionless -configuration Debug -destination 'platform=macOS' build
```

Debug builds accept `-DebugAgentBundleID <id>`, which treats that app's status item as the plain symbol;
`-DebugPill "x y width height"`, which places a pretend icon; `-DebugNoAnswer YES`, which acts as if the menu bar never
answers; and `-DebugPrint`, which prints the diagnostics and quits.

The diagnostics say whether Accessibility is allowed, the app's status and language, how each read of `MenuBarAgent`
and `AXVisualSupportAgent` went (how many came back, or why nothing did, and how long it took), and whether the finder
got no answer or answered with nothing. Other apps stay anonymous: only counts, frames and the system's own identifiers
and labels are printed.

```
xcodebuild -project Protectionless.xcodeproj -scheme Protectionless -destination 'platform=macOS' test
```

runs the unit tests (`ProtectionlessTests`). They run inside the app, which stays out of the menu bar while they do, and use made-up
settings files, never the Mac's own.

## Releasing

Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, add `release-notes/<version>.html`, then:

```
Tools/release.sh --notarize --upload
```

It builds, signs and notarizes the app and its DMG, copies the DMG into `~/Apps/beardfm.app`, signs it for Sparkle (key in
the login keychain, account `protectionless`), updates `site/static/protectionless/appcast.xml`, and prints the
`scripts/publish.sh` command that makes it live. Update the version and download links on the site's pages too.

## License

[MIT](LICENSE)
