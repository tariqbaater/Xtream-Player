# Xtream Player

A native macOS IPTV browser and player for Xtream Codes panels and M3U
playlists: Live TV, Movies and Series. Built with SwiftUI and the Command Line
Tools only — no Xcode, no App Store, no notarization.

It is an independent implementation inspired by `Apple TV`.

## Screenshots

| | |
|:--:|:--:|
| <img src="XtreamPlayer/Assets/hero.jpeg" width="470" alt="Movies hero shelf"> | <img src="XtreamPlayer/Assets/shelf.jpeg" width="470" alt="Genre shelves"> |
| **Hero shelf** — one title fills the frame after sign-in | **Shelves** — Continue Watching, genres and provider folders |
| <img src="XtreamPlayer/Assets/search.jpeg" width="470" alt="Search pane"> | <img src="XtreamPlayer/Assets/live-tv.jpeg" width="470" alt="Live TV preview and guide"> |
| **Search** — one field across movies, series and cast | **Live TV** — inline preview with the EPG guide |
| <img src="XtreamPlayer/Assets/categories.jpeg" width="470" alt="Category picker"> | <img src="XtreamPlayer/Assets/sources.jpeg" width="470" alt="Sources, EPG and TMDb settings"> |
| **Categories** — choose which provider folders appear | **Sources** — switch connections, EPG feeds and TMDb |

## Features

### Library

- **Movies first**: a connected Xtream source lands on Movies; M3U playlists,
  which carry Live TV only, still land on Live TV.
- **Apple TV-style hero**: Movies and Series open with a full-bleed carousel
  drawn from the whole visible library, with title, metadata, Play and Info.
- **Discovery shelves**: Continue Watching, genres and provider folders below
  the hero. Sidebar rows open the full poster grid for Favorites, For You,
  Continue Watching, a genre or a folder.
- **Search**: the sidebar Search row opens a dedicated cross-library pane.
  It searches movie and series titles plus cast, ranks exact and prefix
  matches first, and offers a Browse grid of genres before you type.
- **Smart sidebar**: Search, Library, Favorites, collapsible Categories and
  Genres. The category picker hides provider folders everywhere, including
  search, favorites and recommendations. Section reload controls show a
  spinner while fetching.
- **Custom window chrome**: traffic lights and the sidebar toggle fade in at
  the top-left on hover, stay pinned to the expanded sidebar, and disappear
  during playback.
- **Favorites, Continue Watching and For You**: persisted locally. For You
  builds a genre profile from favorites and finished titles.
- **Collections**: optional TMDb matching groups sequels and trilogies into
  year-ordered sets with **Play All** and automatic next-movie playback.
- **Sorting**: provider order, name, rating, year or recently added, stored per
  section.
- **Details and trailers**: artwork, year, rating, genres, plot, cast, director
  and release date, plus a trailer popup when the provider supplies one.

### Live TV

- Inline channel preview with an **On now** panel and EPG guide.
- XMLTV feeds matched by provider EPG id first, then channel name.
  The default guide is epgshare01's beIN feed; more feeds can be added and
  merged under Account → Switch Sources… → EPG.
- **Guide time correction**: each feed can read its printed clock either in the
  feed's own offset or in this Mac's timezone, with a ±30 min nudge. Ripper
  feeds often stamp one offset for every channel, which is why a schedule can
  read hours late; the EPG tab flags that mismatch and the fix applies without
  downloading the feed again.
- Previous/next channel stepping inside the folder the channel came from.
- Optional preview autoplay; preview stops when the app is hidden or minimised.

### Playback

- VLCKit for live, movies and episodes, including HEVC-in-TS 4K streams.
- Custom transport: ±10 s skip, previous/next episode or channel, scrub bar,
  mute, volume gestures, full screen and auto-hiding chrome.
- Resume seeks retry until the demuxer is ready, so playback continues where
  you left off.
- Up Next card in the final 25 seconds of an episode.
- Episode picker, channel list inside the player, and a details panel.
- Embedded subtitle tracks, external files, drag-and-drop import, delay and
  appearance controls, plus optional OpenSubtitles search under Account →
  Switch Sources… → Subtitles.
- AirPlay through a separate AVFoundation cast session; the main player stays
  on VLCKit.

### Commands

- `⌘K` command palette with searchable, state-aware actions.
- Themed in-app dropdowns for sort, account and source controls.

## Requirements

- macOS 14 or later
- Command Line Tools: `xcode-select --install`
- VLCKit 3.7.x (see below)

## Installation

### 1. Install VLCKit

VLCKit is not checked in (the framework is ~79 MB). Download it once and place
the framework next to the sources:

```bash
cd XtreamPlayer
mkdir -p Vendor && cd Vendor
curl -LO https://download.videolan.org/pub/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz
tar xf VLCKit-3.7.3-*.tar.xz
mv "VLCKit - binary package/VLCKit.xcframework/macos-arm64_x86_64/VLCKit.framework" .
rm -rf "VLCKit - binary package" VLCKit-*.tar.xz
```

`build.sh` expects `Vendor/VLCKit.framework`, embeds it in the app, adds the
runtime rpath and re-signs it ad-hoc.

### 2. Build and run

```bash
cd XtreamPlayer
./build.sh
```

This compiles all `Sources/**/*.swift` files, assembles
`build/XtreamPlayer.app`, ad-hoc signs it and launches it. Use
`./build.sh --no-launch` to build only.

It also writes a drag-to-Applications installer:

```bash
open build/XtreamPlayer.dmg
```

The app icon is generated from `Assets/AppIcon.png`; `Tools/make-icon.swift`
can redraw it if the source is missing.

Because the app is ad-hoc signed, macOS may block the first launch on another
Mac. Control-click the app and choose **Open**, or clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/XtreamPlayer.app
```

## Install with an AI assistant

Not comfortable with the terminal? Copy the prompt in
[AI-INSTALL.md](AI-INSTALL.md) into an AI agent that can run commands on your
Mac (Claude Code, Codex CLI, Cursor, or similar). It checks the macOS version,
installs the Command Line Tools, downloads VLCKit, builds the app, clears the
quarantine flag and reports back. Never give an assistant your IPTV credentials —
you type those into the app yourself.

## Signing in

### Xtream

| Field    | Example                                                   |
| -------- | --------------------------------------------------------- |
| Server   | `http://example.com:8080` (a bare `host:port` also works) |
| Username | provider username                                         |
| Password | provider password                                         |

Xtream sources provide Live TV, Movies and Series. The sidebar dot turns green
when the panel accepts the login; expiry and connection count come from the
panel's `user_info`.

### M3U

Choose **M3U** and supply either a playlist URL or the pasted playlist content,
including `#EXTM3U` and `#EXTINF` lines. Channel names, groups, logos and stream
URLs are read from the playlist. **M3U sources provide Live TV only.**

### Multiple sources

Every connection is saved under its own name and keeps its own catalog cache,
hidden folders and genre preferences. Click the source card in the sidebar or
open **Account → Switch Sources…** to switch, rename, remove, or configure EPG,
TMDb and subtitles. Sources are restored on launch when "Remember" and
automatic sign-in are enabled.

## Keyboard shortcuts

| Shortcut           | Action                                 |
| ------------------ | -------------------------------------- |
| `⌘1` / `⌘2` / `⌘3` | Live TV / Movies / Series              |
| `⌘R`               | Reload current section                 |
| `⌘F`               | Find / open search                     |
| `⇧⌘F`              | Favorites                              |
| `⇧⌘C`              | Continue Watching                      |
| `⌘K`               | Command palette                        |
| `⌘/`               | Show or hide sidebar                   |
| `⌘W`               | Close player                           |
| `⇧⌘Q`              | Sign out                               |
| `Esc`              | Close player, details or episode panel |

Inside the player: `Space` play/pause, `←`/`→` skip 10 seconds, `↑`/`↓` volume,
`M` mute, `F` full screen.

## Test without a provider

`mock/server.py` is a self-contained Xtream panel with 24 live channels,
18 movies, 10 series, generated artwork and real HLS + MP4 streams:

```bash
cd XtreamPlayer
python3 mock/server.py      # http://127.0.0.1:8099
```

Sign in with **`test` / `test`**. Any other credentials are rejected, which is
useful for checking the error path.

`mock/sample.m3u` points at the same streams for trying the M3U source:

```bash
python3 -m http.server 8100 --directory mock
# Playlist URL: http://127.0.0.1:8100/sample.m3u
```

Shell checks for layout, EPG matching and playback routing live in `Tools/`,
for example `./Tools/check-engine-selection.sh`.

## Project structure

```
XtreamPlayer/
├── Sources/
│   ├── App/            app entry, menu commands, root view
│   ├── Models/         Xtream, M3U, EPG, genre and source models
│   ├── Services/       Xtream API, playback, TMDb, EPG, subtitles
│   ├── State/          AppState: session, catalogs, filters, playback
│   ├── Storage/        catalog, EPG, Keychain and library persistence
│   └── Views/
│       ├── Browser/    sidebar, hero, search, collections, cards
│       ├── Detail/     metadata, series picker, trailers
│       ├── Live/       preview, On now, EPG guide
│       ├── Player/     VLCKit chrome, transport and side panels
│       ├── Settings/   login, sources, EPG, TMDb, subtitles, categories
│       └── Shared/     theme, dropdowns, shared components
├── Assets/             app icon source
├── mock/               local Xtream panel and sample M3U
├── Tools/              icon generator and shell checks
├── Vendor/             VLCKit.framework (downloaded, git-ignored)
├── Info.plist          bundle metadata and ATS exception for HTTP panels
└── build.sh            compile, bundle, sign, create DMG, launch
```

## Data and credentials

Catalogs, artwork and playback state live in:

```
~/Library/Application Support/XtreamPlayer/
├── catalog-<source>-live.json
├── catalog-<source>-movies.json
├── catalog-<source>-series.json
├── library.json            favorites and resume points
├── movie-years.json
├── movie-genres-*.json
├── sources.json
└── Artwork/                account-scoped image cache
```

Each source keeps its own catalog files. Live listings are reused for 12 hours;
Movies and Series for 7 days. A refresh failure never wipes the usable saved
copy. Artwork uses a disk + decoded-memory cache and is refetched only when its
URL changes.

The `library.json` file also holds favorites and resume progress. To reset
everything:

```bash
rm -rf ~/Library/Application\ Support/XtreamPlayer
```

Credentials for sources added with "Remember" are stored in the macOS Keychain
(service `com.tariq.XtreamPlayer.credentials`), not in `sources.json`. Sign Out
removes saved sources and Keychain items; catalog and artwork files stay until
that source is deleted. The last server and username remain to prefill the
form.

## Architecture

One app target, organised as a modular monolith — see
[docs/adr/0001-modular-monolith.md](docs/adr/0001-modular-monolith.md) for why.
`AppState` composes the stores (EPG lives in `EPGStore`, TMDb enrichment in
`TMDbMetadataEnricher`) instead of owning every domain itself.

## Contributing

Build instructions are above; [CONTRIBUTING.md](CONTRIBUTING.md) covers the
shell guards and style, [SECURITY.md](SECURITY.md) the threat model, and
[CHANGELOG.md](CHANGELOG.md) what changed in each release.

## License

MIT — see [LICENSE](LICENSE). You may use, modify and redistribute the app,
including commercially, as long as the copyright notice and licence text stay
with it. The app itself is an independent implementation: no third-party
player code or artwork is bundled, and VLCKit is downloaded separately under its
own licence (LGPL 2.1).

## Notes

- **App Transport Security**: `NSAllowsArbitraryLoads` is enabled because IPTV
  panels and artwork are often plain HTTP. Keep it as the only key in that
  dictionary; per-domain exceptions would cancel the blanket exception.
- **Signing**: ad-hoc signing is enough for personal use. Distributing to other
  Macs would require a Developer ID certificate and notarization.
- **AeroSpace**: to keep the player floating:
  ```toml
  [[on-window-detected]]
  if.app-id = 'com.tariq.XtreamPlayer'
  run = 'layout floating'
  ```
