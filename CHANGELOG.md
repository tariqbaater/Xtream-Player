# Changelog

All notable changes to Xtream Player are recorded here. The app is
ad-hoc-signed and built from source; there is no auto-update channel yet, so
versions are tags plus a DMG.

## [Unreleased]

### Added
- TMDb episode metadata on series details: stills, canonical titles,
  synopses, runtimes, community scores and the show certification.
- In-player episode picker: two-pane layout with season pills and a selected
  episode panel.
- Horizontal episode shelf on the details page with an Apple TV-style season
  popup.
- MIT license and an AI-assisted install guide (`AI-INSTALL.md`).
- CI workflow: build plus all shell guards on every push and PR.

### Changed
- Sign-in now lands on Movies for Xtream sources (Live TV for M3U playlists).
- Menus and dialogs restyled after Apple popovers: lighter menu surface,
  Apple menu metrics, one shared dialog chrome, system-red destructive actions.
- Sidebar icons: TV, film strip, clapperboard, grid, history clock, star.
- Subtitle panel compacted; external-file import removed; delay controls are
  one-tap chips with engine readback.

### Fixed
- EPG schedules from ripper feeds that stamp a single offset now align to the
  local timezone, per feed, with a manual shift.
- Black strip above the windowed player and the oversized player top bar.
- Subtitle delay offset is re-applied after track/slave changes instead of
  being silently dropped by libVLC.

## [1.0] — initial open-source release

Native macOS IPTV browser/player for Xtream Codes and M3U: Live TV with EPG
preview and guide, Movies and Series with hero shelves, search, favorites,
Continue Watching, For You, TMDb collections, subtitles ( embedded, online,
appearance and timing), AirPlay casting and a command palette.
