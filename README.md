# Protectionless

A Mac app with one job: hide the **System & App Protection Override** icon that macOS 27.3 puts in the menu bar.
It is a direct download from [beard.fm/app/protectionless](https://beard.fm/app/protectionless/), updated by Sparkle.

## How it works

- `IconFinder` asks the Accessibility API where the icon is. macOS shows it in one of three forms:
  a Live Activity pill among the menu bar items, hosted by `MenuBarAgent`; on a MacBook with a camera capsule, the same
  activity around the camera, in `MenuBarAgent`'s `ax-center-hud-window`; or, with the Live Activity turned off, a plain
  stack symbol that is a status item of `AXVisualSupportAgent`.
- `CoverWindow` puts a window over it. The macOS 27 menu bar is see-through, so no fixed colour would match. The window
  server takes a patch of the bar on each side of the icon and repeats it across in mirrored copies, fading from one side
  to the other. Around the camera it also redraws the black capsule at the size of the camera area. The app never receives those pixels, so it needs no Screen Recording access.
- `Hider` looks for the icon five times a second, moves the cover with it, and takes it away when the icon or the menu
  bar goes (full screen, auto-hide).

The icon is covered, not removed, and no app's permissions change. The app has no menu bar icon: opening it shows its
window, and started at login it stays out of sight.

`CoverWindow` uses `CABackdropLayer`, the private layer behind `NSVisualEffectView`. It is checked before use and falls
back to a blur, but test it on each macOS update. It also rules out the Mac App Store.

## Known limits

- Reading the menu bar counts as controlling the Mac, so Protectionless itself is one of the apps the icon lists.
- A sharp line in the wallpaper right behind the icon gets a small ripple.
- The camera capsule was built from a mock-up: check it on a real MacBook (Copy Diagnostics in the app's window).
- Multiple displays have not been tested.

## Building

```
xcodebuild -project Protectionless.xcodeproj -scheme Protectionless -configuration Debug -destination 'platform=macOS' build
```

Debug builds accept `-DebugAgentBundleID <id>`, which treats that app's status item as the plain symbol;
`-DebugPill`, `-DebugCapsule` and `-DebugCamera "x y width height"`, which place a pretend icon; and `-DebugPrint`, which
prints the diagnostics and quits.

## Releasing

Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, add `release-notes/<version>.html`, then:

```
Tools/release.sh --notarize --upload
```

It builds, signs and notarizes the app and its DMG, copies the DMG into `~/Apps/beardfm.app`, signs it for Sparkle (key in
the login keychain, account `protectionless`), updates `site/static/protectionless/appcast.xml`, and prints the
`scripts/publish.sh` command that makes it live. Update the version and download links on the site's pages too.
