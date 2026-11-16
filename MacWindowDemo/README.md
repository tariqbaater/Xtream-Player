# MacWindowDemo

A minimal, genuinely resizable **Mac** app — built and launched on this Mac with
only the Command Line Tools (no Xcode, no App Store, no notarization).

It exists to demonstrate the point from the investigation: the window lock in
`V A R` comes from the app's `Info.plist` (`UIRequiresFullScreen`) and Apple's
App Store signature, not from macOS. Your own build controls both.

## Build and run

```bash
cd MacWindowDemo
./build.sh
```

`build.sh` compiles the Swift sources, assembles `build/MacWindowDemo.app`,
ad-hoc signs it (`codesign --sign -`), and opens it.

## What to try

- Drag any edge or corner: the window resizes freely (minimum 640×420).
- The grid reflows with width — 4 columns at ~1100 pt, 6 at ~1440 pt.
- The badge in the top-right shows the live window size.

Verified on this machine by setting the window through the Accessibility API:

| Requested | Result |
|---|---|
| 900 × 700 | 900 × 700 |
| 1100 × 800 | 1100 × 800 |
| 1189 × 892 | 1189 × 892 |
| 1400 × 900 | 1400 × 900 |

(For comparison, the App Store `V A R` app ignores every one of those requests.)

## Files

- `Sources/App.swift` — `WindowGroup`, default size, min size, resizability
- `Sources/ContentView.swift` — sidebar + adaptive `LazyVGrid`, live size readout
- `Info.plist` — bundle metadata for a native Mac app
- `build.sh` — compile + bundle + ad-hoc sign + launch
- `IPAD-ON-MAC.md` — what to change if you build the same app as an iOS app

## Note on AeroSpace

AeroSpace tiles windows and can fight manual resizing. For a native app this is
fine (it tiles normally). For a fixed-size window like the App Store `V A R`, add:

```toml
[[on-window-detected]]
if.app-id = 'com.CodeMasters.VAR'
run = 'layout floating'
```
