# Xtream Player

A native macOS IPTV player for Xtream Codes panels — Live TV, Movies and Series —
written in SwiftUI and built with the Command Line Tools only (no Xcode, no
App Store, no notarization).

It was started after finding that the App Store app `V A R` is a locked 4:3
iPad scene on the Mac. This is an independent implementation: it talks to the
same kind of provider API, but none of its code or assets are used.

## Build and run

```bash
cd XtreamPlayer
./build.sh
```

`build.sh` compiles `Sources/*.swift`, assembles `build/XtreamPlayer.app`,
ad-hoc signs it, and launches it. Use `./build.sh --no-launch` to build only.

Requirements: macOS 14+, Command Line Tools (`xcode-select --install`). No Xcode.

## Sign in

Enter the same details you use in any other IPTV app:

| Field | Example |
|---|---|
| Server | `http://example.com:8080` (a bare `host:port` also works) |
| Username | your provider username |
| Password | your provider password |

The green dot in the sidebar means the panel accepted the login; the expiry
date and connection count come from the panel's `user_info`.

## Test without a provider

`mock/server.py` is a self-contained Xtream panel with 24 live channels,
18 movies, 10 series, generated artwork and a real HLS + MP4 stream (built once
with `ffmpeg`):

```bash
python3 mock/server.py      # http://127.0.0.1:8099
```

Then sign in with **`test` / `test`**. Any other credentials are rejected, which
is useful for checking the error path. This was used to verify the app
end-to-end: login, all three catalogs, categories, search, series detail with
seasons/episodes, and playback of live and VOD streams.

## What it does

- **Login** against `player_api.php`, with clear errors for bad credentials,
  unreachable hosts and timeouts.
- **Live TV / Movies / Series** loaded from the panel, each with its categories.
- **Search** across the current section, plus a category filter in the sidebar.
- **Adaptive grid** — posters for VOD, 16:9 tiles for channels — that reflows
  from a narrow window up to full screen.
- **Series detail** with season picker and episode list.
- **Playback** with the native AVPlayer surface (floating controls, picture in
  picture, full-screen button). `Esc` or the close button returns to the grid.
- **Session panel** with expiry, max connections and "Sign out".
- **Favorites**: star overlay on any channel/movie/poster; click to star/unstar.
  Favorites appear as a sidebar row and folder card, and are persisted in
  `library.json`. The "For You" (Suggested) row picks from favorited categories.
- **Continue Watching**: sidebar row with red folder card; poster shows a progress
  bar; resume seek on playback restart; direct episode replay from the shelf.
- **For You**: purple sidebar row, picks items from favorited categories (cap 60),
  excludes favorites/finished, derived locally.

Keyboard shortcuts: `⌘1` Live, `⌘2` Movies, `⌘3` Series, `⌘R` reload section,
`⌘W` close player, `⇧⌘Q` sign out, `⌘D` Favorites, `⇧⌘L` Continue Watching.

## Layout

```
XtreamPlayer/
├── Sources/
│   ├── App.swift            WindowGroup, menu commands, root view
│   ├── AppState.swift       session, catalogs, filters, playback state
│   ├── LoginView.swift      login form
│   ├── MainView.swift       sidebar, top bar, adaptive grid, cards
│   ├── PlayerView.swift     AVPlayerView host + overlay chrome
│   ├── SeriesDetailView.swift  seasons and episodes sheet
│   ├── Models.swift         Xtream models with tolerant decoding
│   ├── XtreamAPI.swift      panel endpoints and stream URL builder
│   └── Theme.swift          palette, image/state components
├── Info.plist               bundle metadata + ATS exception for HTTP panels
├── build.sh                 compile → bundle → ad-hoc sign → launch
└── mock/                    local test panel (server.py + generated media)
```

### API contract used

```
GET /player_api.php?username=…&password=…                      account
GET /player_api.php?…&action=get_live_categories               categories
GET /player_api.php?…&action=get_live_streams                  channels
GET /player_api.php?…&action=get_vod_categories                categories
GET /player_api.php?…&action=get_vod_streams                   movies
GET /player_api.php?…&action=get_series_categories             categories
GET /player_api.php?…&action=get_series                        series
GET /player_api.php?…&action=get_series_info&series_id=…       seasons/episodes

http://host:port/live/{user}/{pass}/{stream_id}.m3u8
http://host:port/movie/{user}/{pass}/{stream_id}.{ext}
http://host:port/series/{user}/{pass}/{episode_id}.{ext}
```

Decoding is deliberately lenient: IDs, ratings and numbers arrive as either
strings or integers depending on the panel.

## Playback limits (important)

AVFoundation handles **HLS (`.m3u8`) and MP4** well. It cannot play:

- **MPEG-TS** live streams (`/live/{user}/{pass}/{id}.ts`) — only the HLS
  variant of a live channel works.
- **MKV** and other containers — many providers serve VOD as `.mkv`, and those
  streams will show an error card.

When that happens the app says so explicitly. Adding a VLC-based engine
(libVLC / MobileVLCKit's macOS counterpart) would cover everything the App
Store app supports. That's the next significant piece if your provider uses TS
or MKV heavily.

## Artwork cache

The app caches poster/artwork in an in-memory NSCache with a 512 MB on-disk
URLCache. Images load over HTTPS (UA header); URLs quoted with `\/` or containing
spaces/non-ASCII are percent‑encoded tolerant. The cache lives at:

```
~/Library/Application Support/XtreamPlayer/
```

To clear it (e.g. to force a fresh download):

```bash
rm -rf ~/Library/Application\ Support/XtreamPlayer
```

The cache also stores the `library.json` favorites and resume progress.

## Credentials

Stored in this app's `UserDefaults` (`~/Library/Preferences/com.tariq.XtreamPlayer.plist`)
as plain text, only when "Remember credentials" is checked. For a local tool
that's usually acceptable; a Keychain-backed store is the obvious improvement
before sharing the app.

Clearing them:

```bash
defaults delete com.tariq.XtreamPlayer
```

## Notes

- **AeroSpace**: it tiles new windows. If you want this player floating, add:
  ```toml
  [[on-window-detected]]
  if.app-id = 'com.tariq.XtreamPlayer'
  run = 'layout floating'
  ```
- `NSAppTransportSecurity → NSAllowsArbitraryLoads` is enabled because IPTV
  panels and artwork are commonly served over plain HTTP. If you ever ship the
  app, tighten that and prefer HTTPS panels.
- For personal use, ad-hoc signing is enough. Distribution to others would need
  a Developer ID certificate and notarization.

## Episode picker inside the player

Playing a series episode shows an **Episodes** side panel (invoked with the
list button in the player top bar). It has:

- Season chips (S1, S2, S3 …) at the top; clicking switches season without
  closing the player.
- Each episode row shows a "Playing" indicator, a "Resume HH:MM:SS" label if
  partially watched, and episode title.
- Clicking an episode seeks to that point and updates the player instantly.

The panel respects the continue‑watching state: the last-played episode is
highlighted and can be replayed from its resume position.
