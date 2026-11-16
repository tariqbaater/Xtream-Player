# Building the same app as an iPad app that runs on Mac

This path needs full **Xcode** (this machine currently has only the Command Line
Tools). Once Xcode is installed:

1. Create an **iOS App** target (SwiftUI or UIKit + scene lifecycle).
2. In the target's **General** tab, turn **Requires full screen** OFF.
3. In the **Info** tab, enable all four orientations:
   - Portrait
   - Portrait Upside Down
   - Landscape Left
   - Landscape Right
4. Optionally add `UISupportsTrueScreenSizeOnMac = YES` for 1:1 pixels in
   full-screen mode.
5. Select the run destination **My Mac (Designed for iPad)** and run.

## The exact Info.plist keys

```xml
<key>UIRequiresFullScreen</key>
<false/>

<key>UISupportedInterfaceOrientations</key>
<array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationPortraitUpsideDown</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
</array>

<!-- optional: edge-to-edge, 1:1 pixel rendering in full screen -->
<key>UISupportsTrueScreenSizeOnMac</key>
<true/>
```

`UIRequiresFullScreen = true` (what `V A R` ships) is the switch that puts the
app into the fixed compatible-iPad-size compatibility mode. Apple documents the
behaviour here:

- <https://developer.apple.com/documentation/bundleresources/information-property-list/uirequiresfullscreen>
- <https://developer.apple.com/documentation/apple-silicon/providing-an-edge-to-edge-full-screen-experience-in-your-ipad-app-running-on-a-mac>

## Signing

- Local iPad-on-Mac run: an Apple ID **personal team** is enough (certificates
  expire after 7 days; a paid account gives a year).
- Mac Catalyst / native Mac: **Sign to Run Locally** (ad-hoc) is enough.
- The `"developer did not intend for it to run on this Mac"` check applies to
  **App Store-distributed** iOS apps. It does not apply to your own builds.

## Mac Catalyst alternative

If your existing code is UIKit, a Catalyst target is usually the smallest change
to get a real resizable Mac window with menus and keyboard shortcuts:

- Add a Mac Catalyst destination to the iOS target.
- Keep `UIRequiresFullScreen` out of the Catalyst build.
- Handle size classes; do not hardcode frames.

Catalyst gives a native `NSWindow` instead of the scaled 4:3 iPad scene, so you
avoid the letterboxing that a Designed-for-iPad window always has.
