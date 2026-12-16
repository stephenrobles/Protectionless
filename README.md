# Protectionless

A Mac app with one job: hide the **System & App Protection Override** icon that macOS 27.3 puts in the menu bar.
It is a direct download from [beard.fm/app/protectionless](https://beard.fm/app/protectionless/), updated by Sparkle.

## How it works

- `IconFinder` asks the Accessibility API where the icon is. macOS shows it in one of two forms, and both are covered:
  a Live Activity pill hosted by `MenuBarAgent`, or, with the Live Activity turned off, a plain stack symbol that is a
  status item of `AXVisualSupportAgent`.
- `CoverWindow` puts a window over it. The macOS 27 menu bar is see-through, so no fixed colour would match. The window
  server samples a 2-point sliver of the bar on each side of the icon and repeats it across, fading from one side to the
  other. The app never receives those pixels, so it needs no Screen Recording access.
- `Hider` looks for the icon five times a second, moves the cover with it, and takes it away when the icon or the menu
  bar goes (full screen, auto-hide).

The icon is covered, not removed, and no app's permissions change. The app has no menu bar icon: opening it shows its
window, and started at login it stays out of sight.

`CoverWindow` uses `CABackdropLayer`, the private layer behind `NSVisualEffectView`. It is checked before use and falls
back to a blur, but test it on each macOS update. It also rules out the Mac App Store.

## Known limits

- A sharp diagonal line in the wallpaper right behind the icon gets smeared.
- Multiple displays have not been tested.

## Building

```
xcodebuild -project Protectionless.xcodeproj -scheme Protectionless -configuration Debug -destination 'platform=macOS' build
```

Debug builds accept `-DebugAgentBundleID <id>`, which treats that app's status item as the plain symbol, for testing.

## Releasing

Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, add `release-notes/<version>.html`, then:

```
Tools/release.sh --notarize --upload
```

It builds, signs and notarizes the app and its DMG, copies the DMG into `~/Apps/beardfm.app`, signs it for Sparkle (key in
the login keychain, account `protectionless`), updates `site/static/protectionless/appcast.xml`, and prints the
`scripts/publish.sh` command that makes it live. Update the version and download links on the site's pages too.
