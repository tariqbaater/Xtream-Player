# Xtream Player

A native macOS IPTV player for Xtream Codes panels and M3U playlists — Live TV,
Movies and Series — written in SwiftUI and built with the Command Line Tools only
(no Xcode, no App Store, no notarization).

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

It also writes a drag-to-Applications installer:

```
build/XtreamPlayer.dmg
```

Open the DMG and drag **XtreamPlayer** onto **Applications**. The app icon comes
from `Assets/AppIcon.png` (1024 px); `build.sh` converts it to `AppIcon.icns`
with `sips` and `iconutil`, both part of macOS. `Tools/make-icon.swift` redraws
the PNG if it is ever missing, so the icon is reproducible without an image
editor.

Because the app is ad-hoc signed rather than notarised, macOS may refuse the
first launch *on another Mac*: Control-click (or right-click) the app and choose
**Open**, or clear the download flag with
`xattr -dr com.apple.quarantine /Applications/XtreamPlayer.app`. Built and run
locally, no prompt appears.

Requirements: macOS 14+, Command Line Tools (`xcode-select --install`). No Xcode.

### VLCKit (required)

MKV and MPEG-TS playback comes from VLCKit, which is **not** checked in (the
framework binary alone is ~79 MB). Download the macOS build once and unpack it
next to the sources:

```bash
cd XtreamPlayer
mkdir -p Vendor && cd Vendor
curl -LO https://download.videolan.org/pub/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz
tar xf VLCKit-3.7.3-*.tar.xz
mv "VLCKit - binary package/VLCKit.xcframework/macos-arm64_x86_64/VLCKit.framework" .
rm -rf "VLCKit - binary package" VLCKit-*.tar.xz
```

That leaves `Vendor/VLCKit.framework` (universal arm64 + x86_64), which is the
only path `build.sh` looks for. It embeds the framework under
`Contents/Frameworks`, adds an `@executable_path/../Frameworks` rpath and
re-signs it ad-hoc. Newer 3.7.x archives from the same directory work too.

## Sign in

The login form has a **Source** switch: **Xtream** or **M3U**, plus a **Source
Name** so each connection can be labelled (for example "Home Xtream" or
"Living Room M3U"). The login can be reopened from **Account → Switch Sources…**
in the top bar or **Add Source** in the source list, so providers can be added
without signing out first.

### Xtream

Enter the same details you use in any other IPTV app:

| Field | Example |
|---|---|
| Server | `http://example.com:8080` (a bare `host:port` also works) |
| Username | your provider username |
| Password | your provider password |

The green dot in the sidebar means the panel accepted the login; the expiry
date and connection count come from the panel's `user_info`. Xtream sources
provide Live TV, Movies and Series.

### M3U

Choose **M3U** and supply either:

- **Playlist URL** — an `http://` or `https://` address for the playlist, or
- **M3U Content** — paste the complete playlist, including `#EXTM3U` and the
  `#EXTINF` channel lines.

Channel names, groups (`group-title` or `#EXTGRP`), logos (`tvg-logo`) and the
final stream URLs are read from the playlist. Groups become Live TV folders and
the folder visibility settings work exactly as they do for Xtream. **M3U sources
provide Live TV only** — Movies and Series need the provider's VOD detail
endpoints, so those sections are hidden while an M3U source is active.

### Multiple sources

Every connection you add stays in the source list under the name you gave it.
Click the source name in the sidebar (the card with the green dot) to see all
saved sources and switch with one click — no sign-out, no credential prompt.
**Account → Switch Sources…** in the top bar opens the same list with rename and
remove controls, plus an **EPG** tab where several XMLTV feeds can be added and
merged. Each source keeps its own catalog cache, hidden folders and genre
preferences, so switching back is instant and never mixes listings.

Only sources added with "Remember … on this Mac" enabled survive a relaunch;
the rest stay available until **Sign Out**. The active source is restored on
launch when automatic sign-in is enabled. Xtream credentials are checked once
with the panel; an M3U playlist is stored locally and restored without a
network request. **Sign Out** clears every saved source and its cached listing.

Xtream has no session token — every `player_api.php` call carries the
credentials — so this is the closest thing to a persistent login.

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

`mock/sample.m3u` is a small channel list pointing at the same mock streams.
Use it to try the M3U source either by pasting its contents or by serving the
folder and using the URL:

```bash
python3 -m http.server 8100 --directory mock
# Playlist URL: http://127.0.0.1:8100/sample.m3u
```

## What it does

- **Sources**: multiple named Xtream panels (`player_api.php`) and M3U playlists
  (URL or pasted text), switchable by clicking the source name in the sidebar.
  Sources can be added, renamed and removed without signing out. Errors are
  reported in the login form. M3U is Live TV only.
- **Cached catalogs**: each source stores its own Live, Movies and Series
  listings on disk, so switching or relaunching shows folders immediately
  instead of downloading ~22 MB again. Live refreshes after 12 hours; the much
  larger VOD lists after 7 days (or whenever you press Reload).
- **Live preview you control**: autoplay can be switched off, and the preview
  stops while the app is hidden or minimised.
- **Live TV / Movies / Series** loaded from the panel, each with its categories.
- **Recommendation landing page**: Movies and Series open with horizontal rows —
  Continue Watching, For You, then genre rows (Action & Adventure, Comedy, Crime,
  Drama, Fantasy, …) followed by one row per provider folder. Picking a row's
  "See All", a genre in the sidebar or a folder switches to the full poster grid.
- **Genres from the provider**: Series genres come from the `get_series` listing;
  movies have no genre in the list endpoint, so a bounded background pass reads
  `get_vod_info` three titles at a time and caches the answers per account. It
  runs once per catalog version (or when the cache is empty), not on every
  launch. Hidden folders are excluded from genre rows, the sidebar and the
  genre grid.
- **Optional movie collections**: add a TMDb API key in **Account → Switch
  Sources… → TMDb** to enable **Movies → Collections**. It groups your provider's
  movies by TMDb `belongs_to_collection`, so sequels and trilogies are browsed as
  a set; ambiguous titles are skipped rather than guessed. Provider rows that
  append a bare release year, such as `The Bourne Identity 2002`, are matched to
  TMDb's year-free title. Each movie shows its TMDb release year and the grid is
  ordered by year, so a series can be played chronologically. Star individual
  movies from the card or details sheet, or use **Play All** in a collection to
  play the whole set in order. The player autoplays the next movie at the end,
  just like an episode, and its collection button lets you jump to any sequel.
  Search matches collection names, movie titles and years.
  The key is kept in the Keychain, and confirmed matches are
  cached on disk, so repeat visits reuse them without requests. Uncertain or
  failed titles are retried only after a long interval. Removing the key hides
  the feature without touching your library.
- **Collapsible sidebar sections**: chevrons beside CATEGORIES and GENRES expand
  or collapse those lists, and the choice is remembered between launches.
- **In-app dropdowns**: the sort and account controls open themed panels instead
  of native macOS pop-ups. Options and account switches have hover, focus and
  selected states; clicking outside or pressing Escape closes the panel. Sidebar
  sections, folders and genres use the same hover treatment.
- **Category picker**: the slider button beside the sidebar's CATEGORIES header
  (or **Account → Manage Categories…**) chooses which provider folders are shown
  for Live, Movies and Series. Hidden folders also disappear from search,
  favorites, Continue Watching and recommendations. Choices are stored per
  provider account, so they survive reloads, relaunches and sign-out, and a
  different provider keeps its own set.
- **Live browser**: the right pane is an inline preview of the selected channel
  with an **On now** panel above a time-based guide. The guide shows one row per
  channel in the folder picked in the sidebar, programmes laid out on a rolling
  three-hour window, and a live now-line; unmatched channels read **No
  information**. Click a guide row to preview that channel, then click the
  preview (or **Watch**) to hand it to the full player; the preview is torn down
  so the panel's single connection belongs to the player.
- **EPG guide**: XMLTV feeds are matched to channels by the provider's
  `epg_channel_id` first and then by channel name, with punctuation, region and
  quality markers ignored. The default feed is epgshare01's beIN guide; add more
  feeds in the **EPG** tab under **Account → Switch Sources…** to cover channels
  another site carries. Feeds are checked in the order shown and the first one
  with a matching channel supplies its schedule. The tab also offers Open-EPG
  presets and accepts any plain or gzip XMLTV URL. Each parsed feed is cached
  for six hours and reused offline.
- **Channel stepping**: previous/next move through the folder the channel was
  opened from, with a `12 / 81` position readout.
- **Search** across the current section, plus a category filter in the sidebar.
- **Adaptive grid** — posters for VOD, 16:9 tiles for channels — that reflows
  from a narrow window up to full screen.
- **Collapsible chrome**: the sidebar hides from the top bar, and the channel
  list hides from the preview overlay or its header, so video can fill the
  window. Both states persist.
- **Bars that get out of the way**: while a stream plays, the player's top bar
  and transport fade out after a couple of idle seconds and come back on any
  pointer move, click, scroll or key press. They stay put while the pointer
  rests on them, while playback is paused, and while a panel is open.
- **Channels inside the player**: a live stream can open the channel list of
  the folder it came from, switch channels in place and keep playing, without
  going back to the browser. The state persists across channel switches.
- **Sorting** for Movies and Series: provider order, name, provider rating,
  release year, or recently added. Applied per section and remembered.
- **Series detail** with season picker and episode list.
- **One player for every stream**: VLCKit backs live, movies and episodes, so
  the same transport always applies — skip ±10 s, previous/next episode or
  channel, mute and full screen. `Esc` or the close button returns to the grid.
- **AirPlay**: the transport's AirPlay button opens a cast window with Apple's
  native route picker, so a channel, movie or episode can play on an AirPlay TV
  or home box. The main player stays on VLCKit and resumes when the window closes.
- **Up Next**: in the last 25 seconds of an episode, a card offers the following
  episode with a countdown, **Play Now** and **Cancel**. It switches over
  automatically when the episode ends unless cancelled.
- **Details panel** (ⓘ) with artwork, year, rating, genres, plot, cast, director,
  release date and stream URL from the panel's VOD/series metadata. Available in
  the player and, on a movie/series card, before committing to playback.
- **Trailers**: where the provider supplies a `youtube_trailer`, the details
  panel offers a **Trailer** button that plays it in a popup (with an "Open in
  YouTube" fallback). Series trailers arrive with the listing; movie trailers
  come from the same `get_vod_info` request as the details. A playing stream is
  paused while the trailer is open.
- **Session panel** with expiry, max connections and "Sign out".
- **Favorites**: star overlay on any channel/movie/poster; click to star/unstar.
  Favorites appear as a sidebar row, and are persisted in `library.json`.
- **Continue Watching**: sidebar row; poster shows a progress
  bar; resume seek on playback restart; direct episode replay from the shelf.
  A finished series episode is replaced on the shelf by an **Up Next** card for
  its successor, so the place isn't lost when the old row passes 95%. Hovering a
  card reveals a ✕ to remove the entry (also on the right-click menu).
- **Finished titles**: playback progress past 98% moves a title into a local
  history (series episodes are recorded as the series). It never clutters
  Continue Watching with the old episode, but it teaches "For You" what the
  user actually finishes.
- **For You**: sidebar row, builds a genre profile from favorites (weighted 2×)
  and finished titles, then randomly samples matching titles from the whole
  visible library (cap 60). Favorites and finished titles are excluded, hidden
  folders are respected, the sample stays stable between renders, and the shelf
  follows the section's sort order. Panels without genre data fall back to the
  starred-folder hint.

Keyboard shortcuts: `⌘1` Live, `⌘2` Movies, `⌘3` Series, `⌘R` reload section,
`⌘W` close player, `⇧⌘Q` sign out, `⌘D` Favorites, `⇧⌘L` Continue Watching.
`⌘F` focuses search. `Esc` closes the player, the details sheet or the episode
panel.

Inside the player: `Space` play/pause, `←` / `→` back or forward 10 seconds,
`↑` / `↓` volume, `M` mute, `F` full screen. A vertical two-finger trackpad
swipe also changes the volume, with a short on-screen HUD. The level is
remembered between launches.

## Layout

```
XtreamPlayer/
├── Sources/
│   ├── App.swift            WindowGroup, menu commands, root view
│   ├── AppState.swift       session, catalogs, filters, playback state
│   ├── LoginView.swift      login form
│   ├── SavedSource.swift    persisted named source model
│   ├── SourcesView.swift    source list with Sources and EPG tabs
│   ├── LiveBrowserView.swift  preview, on-now panel and EPG guide for Live TV
│   ├── EPGModels.swift      XMLTV guide, channel matching and programme indexes
│   ├── EPGService.swift     XMLTV fetch, gzip decode and parser
│   ├── EPGCache.swift       six-hour parsed-guide cache
│   ├── EPGSourceView.swift  EPG feed picker sheet used by the EPG tab
│   ├── MediaInfoView.swift  normalised metadata, details card and sheet
│   ├── MainView.swift       sidebar, top bar, adaptive grid, cards
│   ├── DropdownMenu.swift   themed in-app dropdowns and hover states
│   ├── Playback.swift       engine picker, AVPlayer/VLC models and surfaces
│   ├── AirPlayRoutePicker.swift  native macOS AirPlay route button
│   ├── AirPlayCastView.swift   opt-in AVFoundation cast session
│   ├── PlayerView.swift     player chrome: transport bar, details, episodes
│   ├── SeriesDetailView.swift  seasons and episodes sheet
│   ├── Models.swift         Xtream models with tolerant decoding
│   ├── XtreamAPI.swift      panel endpoints and stream URL builder
│   └── Theme.swift          design tokens, shadow modifier, state view
├── Vendor/                  VLCKit.framework (downloaded, git-ignored)
├── Info.plist               bundle metadata + ATS exception for HTTP panels
├── build.sh                 compile → bundle → embed/sign VLCKit → launch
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
GET /player_api.php?…&action=get_vod_info&vod_id=…             movie details/year

http://host:port/live/{user}/{pass}/{stream_id}.m3u8
http://host:port/movie/{user}/{pass}/{stream_id}.{ext}
http://host:port/series/{user}/{pass}/{episode_id}.{ext}
```

Decoding is deliberately lenient: IDs, ratings and numbers arrive as either
strings or integers depending on the panel.

## Playback engine

The full player always uses VLCKit: libVLC decodes every container and codec
the panels serve, including the HEVC-in-TS 4K live tier that AVFoundation
renders as audio only. The previous engine split sent HLS through AVFoundation
and broke those 4K channels, so that split is gone. The engine badge reads `VLC`.

AVFoundation is still needed for AirPlay because VLCKit ships no AirPlay output
module (its renderer API currently only knows Chromecast). AirPlay is therefore
a separate, opt-in session: the transport's AirPlay button pauses the VLC player
and opens a cast window that replays the same URL through AVPlayer with Apple's
native route picker. Closing the window tears down that session and resumes VLC
playback. 4K HEVC streams may not cast — the window says so, and the main player
is the reliable path for them. The live preview also stays on VLCKit.

`./Tools/check-engine-selection.sh` guards this: it fails if any full-player
stream type is routed away from VLCKit again.

The custom transport adds what libVLC does not provide when it draws into a
plain `NSView`: previous/next episode (`backward.end` / `forward.end`), −10 s and
+10 s skip, play/pause, a scrub bar with elapsed/total time, full screen, mute,
and a `LIVE` badge for streams with no duration.

In the final 25 seconds of an episode the player offers the next one. The card
shows a countdown and switches when the episode ends; **Cancel** stays put, and
**Play Now** switches immediately.

The ⓘ button in the top-right opens a details panel with the provider's metadata
for the title: artwork, year, ★ rating, duration, genres, plot, cast, director,
release date and the stream URL. Movies come from `get_vod_info`, series from
`get_series_info` (the current episode's plot wins over the series plot) and
live channels from their stream name.

Resume seeks are **not** applied optimistically. libVLC silently ignores a seek
issued before the demuxer knows the media length, so the player holds the saved
position and retries on each time tick until `isSeekable` is true and the seek
lands; AVPlayer seeks on `.readyToPlay`. That is why resuming continues where you
left off instead of restarting.

## Sorting

Movies and Series have a sort chip next to the search field. It shows up once
you are inside a folder (or showing all items / search results); provider
folders themselves keep their own order. The choice is stored per section, so
Movies can be "Year: Newest First" while Series stays in provider order.

| Order | Where the data comes from |
|---|---|
| Provider Order | the panel's own ordering (`num`) |
| Name A–Z / Z–A | title, `localizedStandardCompare` |
| Rating | `rating` from `get_vod_streams` / `get_series` (0–10) |
| Year | series: `releaseDate`; movies: a year in the title, then `get_vod_info` |
| Recently Added | `added` for movies, `last_modified` for series |

Titles the panel didn't rate or date are collected at the bottom instead of
being ranked as zero.

Series carry a `releaseDate` in the list endpoint, so their year sort is instant.
Movies do not: the list only exposes a rating. A year sort therefore reads
`get_vod_info` for the movies currently in view — four at a time, in the
background, while a `Years 120 / 740` counter shows progress and the grid
settles into order as the answers arrive. Results are cached in
`movie-years.json`, so the same folder is instant next time, and the fetch stops
when you leave the listing or start playback (the panel's single connection
belongs to the stream). Listings are capped at 2,000 lookups; anything left
keeps its title-derived year or sorts last.

## Catalog cache and refresh

The provider's list endpoints are large — `get_live_streams` returns ~4.1 MB,
`get_vod_streams` ~6.8 MB and `get_series` ~11.2 MB — and they don't change
minute to minute. Each section is therefore kept in Application Support and
restored on launch instead of being fetched again:

```
~/Library/Application Support/XtreamPlayer/catalog-live.json
~/Library/Application Support/XtreamPlayer/catalog-movies.json
~/Library/Application Support/XtreamPlayer/catalog-series.json
```

A section is refetched only when it is older than its lifetime or when you press
Refresh (⌘R) or Reload Section. Signing back in to the same source reuses the
saved copy; a different source has its own files:

| Section | Saved copy is reused for |
|---|---|
| Live TV | 12 hours (channels come and go with the schedule) |
| Movies | 7 days |
| Series | 7 days |

The age is shown in the account menu (`Lists: Live 2 h ago · Movies 1 d ago`).
A failed refresh never wipes what is on screen: the saved rows stay usable, and
the error only replaces the grid when there is no saved copy at all. The cache
is keyed by source, so switching accounts can't show another provider's rows.
Sign Out keeps the files; deleting the saved source removes them.

## Artwork cache

Artwork uses an app-owned, account-scoped disk cache plus a decoded-memory
cache. Once an image has loaded it is reused on launch, sign-in, scrolling and
offline browsing; provider cache headers are not trusted because many panels
send none. An image is only fetched again when its URL changes or that saved
source is deleted. Images load over HTTPS (UA header); URLs quoted with `\/` or
containing spaces/non-ASCII are percent‑encoded tolerant. The caches live at:

```
~/Library/Application Support/XtreamPlayer/
├── Artwork/                 # per-source image files (768 MB LRU)
└── catalog-*.json           # per-source listings
```

The same folder holds `library.json` (favorites, resume points), the
`movie-years.json` / `movie-genres-*.json` metadata caches; sort choices live in
`UserDefaults` under `sort.movies` / `sort.series`.

To clear everything (e.g. to force a fresh download):

```bash
rm -rf ~/Library/Application\ Support/XtreamPlayer
```

The cache also stores the `library.json` favorites and resume progress.

## Command palette

`⌘K` (also **Playback → Commands…**, or the `⌘` button in the top bar) opens a
searchable command overlay. Type to filter, `↑`/`↓` to move, `Return` to run,
`Esc` to close; rows are also plain buttons for mouse and VoiceOver. **Search**
(or `⌘F`, also **Playback → Find…**) closes the palette and focuses the catalog
search field. Offers are built from current state, so commands for unavailable
sections or a closed player are omitted. The palette installs its arrow-key
handling only while it is on screen and does not change the in-app dropdowns.

## Design system

`Sources/Theme.swift` is the single source of truth for colour, elevation,
dividers, semantic accents and type/radius/spacing scales. Views name roles
(`Theme.fillHover`, `Theme.stroke`, `Theme.TextSize.meta`,
`Theme.Radius.md`, `Theme.Space.sm`, `.themeShadow(.card)`) instead of
repeating raw literals; `StateView` is the shared empty/error state. The
AppKit AirPlay route picker uses `Theme.AppKitColors` for the same
hover/success colours.

New styling belongs in `Theme.swift` first. Tokens intentionally preserve the
existing pixel values, so this pass is structural — a visual change should be
a deliberate edit to a token, not a new inline literal. The spacing scale
still contains near-duplicates (6/7/8/9, 12/14/16); collapsing them needs
side-by-side visual QA. `spacing: 0` and fixed `frame(width:)` dimensions stay
as literals because they are layout facts, not spacing decisions.

## Credentials

For sources added with "Remember credentials" checked, the password, M3U URL
and pasted playlist text live in the macOS Keychain — one generic-password item
per source under the service `com.tariq.XtreamPlayer.credentials`, keyed by the
source id. `~/Library/Application Support/XtreamPlayer/sources.json` holds only
non-secret metadata (name, server, username, host, expiry). Sources added with
"Remember" off never reach either store; their credentials stay in memory until
Sign Out.

Plaintext credentials left by older builds in `UserDefaults` and `sources.json`
are moved into the Keychain on first launch, and the plaintext copies are
removed only once the Keychain copy is confirmed. **Sign Out** deletes every
Keychain item, all saved sources and their playlist files, and turns off
automatic sign-in; the last server and username stay so the form is prefilled.
Removing one source deletes just its own Keychain item.

Because local builds are ad-hoc signed, the Keychain store uses the legacy
`SecKeychain` calls: the newer `SecItem` delete/update APIs reject a re-signed
binary as a different item owner. macOS may ask once to allow access after a
rebuild; choose **Always Allow**.

Clearing the remaining preferences:

```bash
defaults delete com.tariq.XtreamPlayer
```

## Data use

Playback is what costs data, and a live preview is a full stream. Two controls
keep that in check:

- **Auto-play live preview** (account menu) — when off, Live shows the channel
  logo and a **Play preview** button instead of opening a stream on arrival.
- The preview also stops whenever the app is hidden (`⌘H`) or its window is
  minimised, and resumes when it comes back.

Everything else is small by comparison: the listings are fetched at most once
per lifetime (above), artwork is cached on disk and never downloaded twice, and
a `get_vod_info` year lookup is ~2.6 KB per movie (only for the movies in view,
and only once — answers are cached). The EPG feed is a single compressed
download at most every six hours, and only when the Live pane is opened.

## Notes

- **AeroSpace**: it tiles new windows. If you want this player floating, add:
  ```toml
  [[on-window-detected]]
  if.app-id = 'com.tariq.XtreamPlayer'
  run = 'layout floating'
  ```
- `NSAppTransportSecurity → NSAllowsArbitraryLoads` is enabled because IPTV
  panels and artwork are commonly served over plain HTTP. Keep it as the **only**
  key in that dictionary: pairing it with `NSAllowsArbitraryLoadsInWebContent` or
  per-domain exceptions cancels the blanket exception and requests fail with
  `-1022`. If you ever ship the app, tighten that and prefer HTTPS panels.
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
