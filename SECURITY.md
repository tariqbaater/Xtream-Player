# Security

## Reporting a vulnerability

Please do **not** open a public issue for security problems. Use GitHub's
private vulnerability reporting on this repository (Security → Report a
vulnerability), or contact the maintainer privately. Include:

- what is affected and how to reproduce it,
- whether credentials, viewing history, or other users' data could be exposed,
- any logs or screenshots with secrets removed.

You should get an acknowledgement within a few days. Fixes ship as a new DMG
build plus a changelog entry.

## Threat model (as designed)

- **Credentials** for remembered sources live in the macOS Keychain, scoped per
  source. Catalogs, artwork and viewing history are per-source files under
  `~/Library/Application Support/XtreamPlayer`.
- **Logs** (`AppLog`) must never contain passwords, API keys or tokens, and
  URLs are logged by host only.
- **Transport** is the known weak point: many IPTV panels serve plain HTTP, so
  the app opts into `NSAllowsArbitraryLoads`. Treat the network path between
  the Mac and the panel as untrusted — Credentials are sent to the panel on
  every API call (`player_api.php`), as Xtream has no session token.
- **Third-party metadata** (TMDb, OpenSubtitles, XMLTV feeds) is untrusted
  input: all parsers here are written to degrade instead of crash on malformed
  payloads.

If you run a panel you control, prefer HTTPS and a strong password, and keep
the EPG/TMDb/OpenSubtitles keys out of shared machines.
