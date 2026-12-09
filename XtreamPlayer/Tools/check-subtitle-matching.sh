#!/bin/bash
# Regression guard: OpenSubtitles can return popular subtitles for a different
# movie/episode even when a query carries an external id. Auto-load must pick
# the result that actually matches the stream, not the most downloaded one.
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/main.swift" <<'EOF'
import Foundation

// Minimal stand-in for the AppState-owned type so the matching code compiles
// without SwiftUI.
enum CatalogItem {
    enum Kind: String, Codable, Hashable, Sendable { case live, movie, series }
}

func result(
    id: Int,
    release: String,
    title: String?,
    year: Int?,
    tmdb: Int? = nil,
    imdb: Int? = nil,
    parentTMDb: Int? = nil,
    parentIMDb: Int? = nil,
    season: Int? = nil,
    episode: Int? = nil,
    rating: Double = 0,
    downloads: Int = 0,
    hashMatch: Bool = false
) -> OSSubtitleResult {
    OSSubtitleResult(
        fileID: id,
        subtitleID: "\(id)",
        fileName: "\(release).srt",
        language: "en",
        release: release,
        downloadCount: downloads,
        rating: rating,
        hearingImpaired: false,
        aiTranslated: false,
        trusted: true,
        moviehashMatch: hashMatch,
        featureTitle: title,
        featureYear: year,
        featureIMDbID: imdb,
        featureTMDbID: tmdb,
        parentIMDbID: parentIMDb,
        parentTMDbID: parentTMDb,
        season: season,
        episode: episode
    )
}

func top(_ results: [OSSubtitleResult], for query: OSSearchQuery) -> OSSubtitleResult? {
    results.sorted { $0.rankScore(for: query) > $1.rankScore(for: query) }.first
}

var failures = 0
func check(_ label: String, _ condition: Bool) {
    print("\(condition ? "PASS" : "FAIL"): \(label)")
    if !condition { failures += 1 }
}

// Movie identified by TMDB id. The API returns a popular subtitle for a
// completely different title alongside the correct one.
let movieQuery = OSSearchQuery(
    kind: .movie, title: "Dune Part Two", year: 2024,
    tmdbID: 693134, imdbID: 15264534,
    parentTitle: nil, parentTMDbID: nil, parentIMDbID: nil,
    season: nil, episode: nil, moviehash: nil, movieByteSize: nil
)
let wrongPopular = result(
    id: 1, release: "Dune.1984.1080p", title: "Dune", year: 1984,
    tmdb: 438, imdb: 85858, rating: 9, downloads: 500_000
)
let correctMovie = result(
    id: 2, release: "Dune.Part.Two.2024.1080p", title: "Dune Part Two", year: 2024,
    tmdb: 693134, imdb: 15264534, rating: 7, downloads: 10_000
)
check(
    "id-filtered movie query prefers the result with the matching feature id",
    top([wrongPopular, correctMovie], for: movieQuery)?.fileID == 2
)

// Same shape for a series episode: a popular hit from another show must not
// win over the exact show/season/episode match.
let episodeQuery = OSSearchQuery(
    kind: .episode, title: "The Winter King", year: 2023,
    tmdbID: nil, imdbID: nil,
    parentTitle: "The Winter King", parentTMDbID: 12345, parentIMDbID: 98765,
    season: 1, episode: 2, moviehash: nil, movieByteSize: nil
)
let wrongShow = result(
    id: 3, release: "Game.of.Thrones.S01E02", title: "The North Remembers", year: 2011,
    parentTMDb: 1399, parentIMDb: 944947, season: 1, episode: 2,
    rating: 9, downloads: 800_000
)
let correctEpisode = result(
    id: 4, release: "The.Winter.King.S01E02.1080p", title: "The Winter King", year: 2023,
    parentTMDb: 12345, parentIMDb: 98765, season: 1, episode: 2,
    rating: 6, downloads: 4_000
)
check(
    "id-filtered episode query prefers the result with the matching parent id",
    top([wrongShow, correctEpisode], for: episodeQuery)?.fileID == 4
)

// Title-only movie query with a year: a same-name result from the wrong year
// must not beat the right year.
let titleQuery = OSSearchQuery(
    kind: .movie, title: "Dune Part Two", year: 2024,
    tmdbID: nil, imdbID: nil, parentTitle: nil, parentTMDbID: nil, parentIMDbID: nil,
    season: nil, episode: nil, moviehash: nil, movieByteSize: nil
)
check(
    "title-only query with year prefers the result from that year",
    top([wrongPopular, correctMovie], for: titleQuery)?.fileID == 2
)

// Query text must not ship release-group/quality noise.
check(
    "query text strips quality and group tags",
    OSSearchQuery.cleanedTitle("Dune.Part.Two.2024.1080p.WEB-DL.DDP5.1.Atmos.HDR.H.265-GROUP")
        == "Dune Part Two"
)

// Missing echoed metadata is unknown, not a conflict.
let sparse = result(id: 5, release: "Dune.Part.Two.2024", title: nil, year: nil)
check(
    "result without feature details is plausible, not a conflict",
    sparse.matchVerdict(for: movieQuery) == .plausible
)
check(
    "plausible result ranks above a conflicting one",
    sparse.rankScore(for: movieQuery) > wrongPopular.rankScore(for: movieQuery)
)
check(
    "confirmed result ranks above a plausible one",
    correctMovie.rankScore(for: movieQuery) > sparse.rankScore(for: movieQuery)
)

// Punctuation and article differences must not look like a wrong title.
let punctuated = result(
    id: 6, release: "Dune.Part.Two.2024", title: "Dune: Part Two", year: 2024,
    tmdb: 693134, imdb: 15264534
)
check(
    "punctuation-only title differences still confirm",
    punctuated.matchVerdict(for: titleQuery) == .confirmed
)

// Episode hits frequently omit parent ids. Matching season/episode is still a
// valid confirmation; omitted numbers stay neutral rather than conflicting.
let sparseEpisode = result(
    id: 7, release: "The.Winter.King.S01E02", title: nil, year: nil,
    season: 1, episode: 2
)
check(
    "episode hit without parent ids confirms on season/episode",
    sparseEpisode.matchVerdict(for: episodeQuery) == .confirmed
)
let numberlessEpisode = result(
    id: 8, release: "The.Winter.King.S01E02", title: nil, year: nil
)
check(
    "episode hit without season/episode is plausible, not a conflict",
    numberlessEpisode.matchVerdict(for: episodeQuery) == .plausible
)

// Hash queries: only an API-confirmed hash is a confirmed match.
let hashQuery = OSSearchQuery(
    kind: .movie, title: "Dune Part Two", year: 2024,
    tmdbID: nil, imdbID: nil, parentTitle: nil, parentTMDbID: nil, parentIMDbID: nil,
    season: nil, episode: nil, moviehash: "abcdef0123456789", movieByteSize: 1_000_000
)
let hashConfirmed = result(id: 9, release: "Dune.Part.Two", title: nil, year: nil, hashMatch: true)
let hashUnconfirmed = result(id: 10, release: "Dune.Part.Two", title: nil, year: nil, hashMatch: false)
check(
    "confirmed hash outranks an unconfirmed hash",
    hashConfirmed.rankScore(for: hashQuery) > hashUnconfirmed.rankScore(for: hashQuery)
)

// Cleaning must not destroy a title that is only a year, or a hyphenated name.
check("year-only title survives cleaning", OSSearchQuery.cleanedTitle("1917") == "1917")
check(
    "hyphenated title survives cleaning",
    OSSearchQuery.cleanedTitle("Spider-Man.No.Way.Home.2021.1080p.WEB-DL-GROUP")
        == "Spider Man No Way Home"
)
let noisySpiderQuery = OSSearchQuery(
    kind: .movie, title: "Spider-Man.No.Way.Home.2021.1080p.WEB-DL-GROUP", year: 2021,
    tmdbID: nil, imdbID: nil, parentTitle: nil, parentTMDbID: nil, parentIMDbID: nil,
    season: nil, episode: nil, moviehash: nil, movieByteSize: nil
)
let spiderMatch = result(
    id: 11, release: "Spider.Man.No.Way.Home.2021", title: "Spider-Man: No Way Home",
    year: 2021, rating: 5, downloads: 2_000
)
check(
    "punctuation and hyphens do not break title agreement",
    spiderMatch.matchVerdict(for: noisySpiderQuery) == .confirmed
)

if failures > 0 {
    print("\(failures) check(s) failed")
    exit(1)
}
print("PASS: OpenSubtitles auto-load matches the stream, not just popularity")
EOF

swiftc -target arm64-apple-macos14.0 \
    Sources/Models/Models.swift Sources/Services/OpenSubtitlesService.swift "$TMP/main.swift" \
    -o "$TMP/bin/check"
"$TMP/bin/check"
