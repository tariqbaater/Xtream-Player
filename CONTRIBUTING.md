# Contributing

Thanks for helping improve Xtream Player. Bug fixes and small, focused changes
are very welcome; please open an issue or a draft PR first for anything larger.

## Build

Requirements: macOS 14+, Command Line Tools (`xcode-select --install`). No Xcode.

```bash
cd XtreamPlayer
# one-time: download VLCKit into Vendor/ (see README, "Install VLCKit")
./build.sh --no-launch
```

`build.sh` compiles every Swift file under `Sources/`, embeds VLCKit and
ad-hoc-signs the app. It never needs a paid developer account.

## Checks

Run the shell guards before opening a PR. They cover the pure logic that is
easy to regress (EPG matching and time handling, hero paging, subtitle
matching, engine selection):

```bash
for check in Tools/check-*.sh; do bash "$check"; done
```

Plus a test panel with no real provider needed:

```bash
python3 mock/server.py   # http://127.0.0.1:8099, login test/test
```

## Style

- One visual language lives in `Sources/Views/Shared/Theme.swift`. Name a
  token instead of repeating a raw colour, radius or spacing literal.
- Views observe `AppState`; keep new cross-cutting logic in its own store or
  service (see `docs/adr/0001-modular-monolith.md`) rather than growing
  `AppState`.
- Comments explain *why*, and stay short. No long chain-of-thought in code.
- Keep changes surgical: one concern per commit, no drive-by reformatting.

## Commits and pull requests

- Small, descriptive commit subjects (imperative mood is fine, e.g.
  "Fix EPG offset after DST").
- Describe what changed, why, and how you verified it (build + guards + what
  you clicked through).
- If the change alters a user-visible flow, say so explicitly — reviewers
  cannot run every panel by eye.
- Do not commit `Vendor/`, `build/`, credentials, or personal catalog data.
