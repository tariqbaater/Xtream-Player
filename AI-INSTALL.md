# Install Xtream Player with an AI assistant

You do not need to understand the terminal to install this app. Copy the box
below, paste it into an AI agent that can run commands on your Mac (Claude Code,
Codex CLI, Cursor, or ChatGPT with a computer-use agent), and let it do the work.

- Use an agent that can actually run shell commands. A chat-only assistant will
  describe the steps but cannot build the app for you.
- You will be asked to click **Install** when macOS prompts for the Command Line
  Tools. That is expected.
- You will type your own IPTV sign-in inside the app. Never give those details
  to the assistant, and never paste them into a chat.
- The whole install is roughly 100 MB of downloads and a minute or two of
  building.

## Prompt

Copy everything inside the block:

```text
Install the macOS app "Xtream Player" from this public repository for me:

    https://github.com/tariqbaater/Xtream-Player

I am not technical. Do every step yourself in the terminal, verify each step
before moving on, and if something fails either fix it or stop and explain in
plain English exactly what I need to click or type. Do not guess.

1. Check this Mac runs macOS 14 (Sonoma) or later:
       sw_vers -productVersion
   Check the Command Line Tools are installed:
       xcode-select -p
   If that fails, run:
       xcode-select --install
   and wait until I tell you the macOS dialog finished.

2. Clone the repository into my home folder:
       git clone https://github.com/tariqbaater/Xtream-Player.git ~/Xtream-Player

3. Install the playback engine. It is not stored in the repository because the
   binary is about 79 MB. Run exactly:
       cd ~/Xtream-Player/XtreamPlayer
       mkdir -p Vendor && cd Vendor
       curl -LO https://download.videolan.org/pub/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz
       tar xf VLCKit-3.7.3-*.tar.xz
       mv "VLCKit - binary package/VLCKit.xcframework/macos-arm64_x86_64/VLCKit.framework" .
       rm -rf "VLCKit - binary package" VLCKit-*.tar.xz
   Afterwards `Vendor/VLCKit.framework` must exist. Check it with:
       ls -d Vendor/VLCKit.framework

4. Build the app without launching it:
       cd ~/Xtream-Player/XtreamPlayer
       ./build.sh --no-launch
   Success looks like:
       Built: build/XtreamPlayer.app
       Built: build/XtreamPlayer.dmg
   If the build prints errors, stop and show me the first error in full.

5. Install it:
       cp -R ~/Xtream-Player/XtreamPlayer/build/XtreamPlayer.app /Applications/
       xattr -dr com.apple.quarantine /Applications/XtreamPlayer.app
   The second command clears the "unidentified developer" block. Then open it:
       open /Applications/XtreamPlayer.app

6. Tell me whether the app window opened, and read back the sign-in fields it
   shows so I know what to type. I will enter my IPTV server, username and
   password myself.

7. If I ask to test it without a real provider, start the bundled test panel in
   a new terminal tab and leave it running:
       cd ~/Xtream-Player/XtreamPlayer
       python3 mock/server.py
   The app should then accept username "test" and password "test" against
   http://127.0.0.1:8099. This test panel plays sample streams only.

8. Finish by reporting, in plain English:
   - where the app was installed
   - whether it opened
   - every step where I had to click something
   - anything you had to change, and why

Rules:
- Never ask me for IPTV credentials and never put them in a command.
- Do not modify the project's source code. If a step fails, diagnose it instead
  of editing files.
- Ask before deleting anything outside ~/Xtream-Player and /Applications.
- Keep every command visible so I can copy it if I need help later.
```

## If the build fails

Give the assistant the failing command and its full output. The usual causes:

| Symptom | Cause | Fix |
|---|---|---|
| `Missing Vendor/VLCKit.framework` | step 3 did not finish | Re-run step 3, then build again |
| `xcrun: error: unable to find utility` | Command Line Tools missing | `xcode-select --install` |
| `swiftc: command not found` | Command Line Tools missing | `xcode-select --install` |
| Build succeeds, app will not open | quarantine flag | `xattr -dr com.apple.quarantine /Applications/XtreamPlayer.app` |
| App opens, sign-in fails | provider details | Check the server URL includes `http://` or `https://` and the port |

## What you end up with

- `/Applications/XtreamPlayer.app`
- A drag-to-Applications installer at `~/Xtream-Player/XtreamPlayer/build/XtreamPlayer.dmg`
- No background services, no login items, no telemetry. Settings, caches and
  viewing history stay in `~/Library/Application Support/XtreamPlayer`.
