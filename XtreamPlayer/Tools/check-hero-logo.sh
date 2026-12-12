#!/bin/bash
# Regression guard for the hero TMDb title logo.
#
# The provider detail pass and the TMDb logo pass write different halves of
# the same HeroMetadata entry and may finish in either order. Merging must
# keep the logo while taking provider fields from the new details, and the
# downloaded logo size must be the smallest TMDb render that fills the hero.
# It also greps the wiring (merge, prefetch, cross-fade, reload restart) so
# a later edit cannot quietly undo the delay fix.
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat > "$TMP/main.swift" <<'EOF'
import Foundation

// Minimal stand-in for the AppState-owned type so Models.swift compiles
// without SwiftUI.
enum CatalogItem {
    enum Kind: String, Codable, Hashable, Sendable { case live, movie, series }
}

var failures = 0
func check(_ label: String, _ condition: Bool) {
    print("\(condition ? "PASS" : "FAIL"): \(label)")
    if !condition { failures += 1 }
}

let logoURL = URL(string: "https://example.com/logo.png")!
let logoCheckedAt = Date(timeIntervalSince1970: 1_000)
let backdropURL = URL(string: "https://example.com/backdrop.png")!
let detailCheckedAt = Date(timeIntervalSince1970: 2_000)
let withLogo = HeroMetadata(
    logo: logoURL,
    logoCheckedAt: logoCheckedAt,
    plot: "old plot",
    genres: "Old Genre",
    backdrop: URL(string: "https://example.com/old-backdrop.png"),
    runtime: "10 min",
    year: 2000,
    rating: 1,
    checkedAt: Date(timeIntervalSince1970: 1)
)
let provider = HeroMetadata(
    plot: "new plot",
    genres: "Drama",
    backdrop: backdropURL,
    runtime: "90 min",
    year: 2024,
    rating: 8.5,
    checkedAt: detailCheckedAt
)

let merged = withLogo.mergingProviderDetails(provider)
check("provider details after a logo keep the logo", merged.logo == logoURL)
check(
    "provider details after a logo keep the logo check date",
    merged.logoCheckedAt == logoCheckedAt
)
check("plot comes from the new provider details", merged.plot == "new plot")
check("genres come from the new provider details", merged.genres == "Drama")
check("backdrop comes from the new provider details", merged.backdrop == backdropURL)
check("runtime comes from the new provider details", merged.runtime == "90 min")
check("year comes from the new provider details", merged.year == 2024)
check("rating comes from the new provider details", merged.rating == 8.5)
check("a real provider answer is marked", merged.hasProviderDetails)

let nilMerged = withLogo.mergingProviderDetails(nil)
check("nil provider details keep the logo", nilMerged.logo == logoURL)
check(
    "nil provider details keep the logo check date",
    nilMerged.logoCheckedAt == logoCheckedAt
)
check("a failed request does not mark the provider pass", !nilMerged.hasProviderDetails)

let empty = HeroMetadata(checkedAt: Date(timeIntervalSince1970: 1))
let emptyMerged = empty.mergingProviderDetails(nil)
check("no stored logo and nil details has no logo", emptyMerged.logo == nil)
check("no stored logo and nil details stays unasked", !emptyMerged.hasProviderDetails)

check(
    "an empty but real answer is marked",
    HeroMetadata().mergingProviderDetails(HeroMetadata()).hasProviderDetails
)
check(
    "a logo-only entry is not a provider answer",
    !HeroMetadata(logo: logoURL, logoCheckedAt: logoCheckedAt).hasProviderDetails
)
let answeredAfterFailure = withLogo
    .mergingProviderDetails(provider)
    .mergingProviderDetails(nil)
check("an answered entry keeps its plot after a failed request", answeredAfterFailure.plot == "new plot")
check("an answered entry stays answered after a failed request", answeredAfterFailure.hasProviderDetails)

let detailsLogoCheckedAt = Date(timeIntervalSince1970: 3_000)
let detailsWithLogo = HeroMetadata(
    logo: logoURL,
    logoCheckedAt: detailsLogoCheckedAt,
    plot: "provider plot",
    checkedAt: detailCheckedAt
)
let fromDetails = empty.mergingProviderDetails(detailsWithLogo)
check(
    "a details logo is used when the receiver has none",
    fromDetails.logo == logoURL
)
check(
    "a details logo check date is used when the receiver has none",
    fromDetails.logoCheckedAt == detailsLogoCheckedAt
)

check("aspect 1.0 uses w300", HeroLogoRules.tmdbLogoSize(aspectRatio: 1.0) == "w300")
check("aspect 1.5 uses w300", HeroLogoRules.tmdbLogoSize(aspectRatio: 1.5) == "w300")
check("aspect 2.0 uses w500", HeroLogoRules.tmdbLogoSize(aspectRatio: 2.0) == "w500")
check("aspect 2.6 uses w500", HeroLogoRules.tmdbLogoSize(aspectRatio: 2.6) == "w500")
check("aspect 2.7 uses w780", HeroLogoRules.tmdbLogoSize(aspectRatio: 2.7) == "w780")
check("aspect 5.0 uses w780", HeroLogoRules.tmdbLogoSize(aspectRatio: 5.0) == "w780")
check("aspect 0 uses w780", HeroLogoRules.tmdbLogoSize(aspectRatio: 0) == "w780")
check("aspect -1 uses w780", HeroLogoRules.tmdbLogoSize(aspectRatio: -1) == "w780")
check("aspect NaN uses w780", HeroLogoRules.tmdbLogoSize(aspectRatio: .nan) == "w780")

if failures > 0 {
    print("\(failures) check(s) failed")
    exit(1)
}
EOF

swiftc -target arm64-apple-macos14.0 -sdk "$(xcrun --show-sdk-path)" \
    Sources/Models/Models.swift "$TMP/main.swift" \
    -o "$TMP/bin/check"
"$TMP/bin/check"

cat > "$TMP/store.swift" <<'EOF'
import Foundation

enum CatalogItem {
    enum Kind: String, Codable, Hashable, Sendable { case live, movie, series }
}

@main
struct Main {
    static func main() {
        var failures = 0
        func check(_ label: String, _ condition: Bool) {
            print("\(condition ? "PASS" : "FAIL"): \(label)")
            if !condition { failures += 1 }
        }

        do {
            let legacy = try JSONDecoder().decode(HeroMetadata.self, from: Data("{\"checkedAt\":0}".utf8))
            check("a file saved before providerCheckedAt decodes", true)
            check("a legacy entry is not a provider answer", !legacy.hasProviderDetails)

            var answered = HeroMetadata()
            answered.providerCheckedAt = Date(timeIntervalSince1970: 42)
            let data = try JSONEncoder().encode(answered)
            let decoded = try JSONDecoder().decode(HeroMetadata.self, from: data)
            check("providerCheckedAt survives a save and load", decoded.providerCheckedAt != nil)
            check("a loaded answered entry stays answered", decoded.hasProviderDetails)
        } catch {
            check("hero metadata store round trip", false)
            print(error)
        }

        if failures > 0 {
            print("\(failures) check(s) failed")
            exit(1)
        }
    }
}
EOF

swiftc -target arm64-apple-macos14.0 -sdk "$(xcrun --show-sdk-path)" \
    Sources/Models/Models.swift "$TMP/store.swift" \
    -o "$TMP/bin/check-store"
"$TMP/bin/check-store"

failures=0
check() {
    local label="$1" pattern="$2" source="$3"
    if grep -Fq "$pattern" "$source"; then
        printf 'PASS: %s\n' "$label"
    else
        printf 'FAIL: %s\n' "$label"
        failures=$((failures + 1))
    fi
}
check_absent() {
    local label="$1" pattern="$2" source="$3"
    if grep -Fq "$pattern" "$source"; then
        printf 'FAIL: %s\n' "$label"
        failures=$((failures + 1))
    else
        printf 'PASS: %s\n' "$label"
    fi
}

MODELS="Sources/Models/Models.swift"
APPSTATE="Sources/State/AppState.swift"
ENRICHER="Sources/Services/TMDbMetadataEnricher.swift"
HERO="Sources/Views/Browser/ForYouHero.swift"
LOADER="Sources/Views/Browser/ArtworkLoader.swift"
RELOAD_TASK='.task(id: "\(itemIDs)|\(state.heroRequestID)")'

check "the enricher sizes the logo from its aspect ratio" \
    'HeroLogoRules.tmdbLogoSize(aspectRatio: best.aspectRatio)' "$ENRICHER"
check "a failed TMDb logo request is not definitive" \
    'isDefinitive: false' "$ENRICHER"
check_absent "HeroMetadata no longer lives in AppState" \
    'struct HeroMetadata: Codable' "$APPSTATE"
check "HeroMetadata lives in Models" \
    'struct HeroMetadata: Codable' "$MODELS"
check "the provider pass merges into an entry instead of replacing it, so a stored logo survives" \
    'mergingProviderDetails(metadata)' "$APPSTATE"
check "artwork for the whole shortlist is warmed when the hero asks for its metadata" \
    'prefetchHeroArtwork(for: picks)' "$APPSTATE"
check "only a final TMDb answer starts the 30-day wait" \
    'if isDefinitive {' "$APPSTATE"
check "the prefetch reaches the artwork loader" \
    'ArtworkLoader.shared.prefetch(urls: urls, scope: scope)' "$APPSTATE"
check "the typed title waits for the decoded logo" \
    'onImage: { image in logoReady = image != nil }' "$HERO"
check "a stopped or ended state restarts the lookups" \
    "$RELOAD_TASK" "$HERO"
check "the hero request identity exists" \
    "var heroRequestID: String" "$APPSTATE"
check "a cancelled hero request asks for a restart" \
    "heroWorkGeneration &+= 1" "$APPSTATE"
check "load stops hero work without looping the restart" \
    "stopHeroMetadataWork()" "$APPSTATE"
check "a logo-only entry is treated as not asked for details" \
    "hasProviderDetails != true" "$APPSTATE"
check "the loader can prefetch artwork" \
    'func prefetch(urls: [URL], scope: String) async' "$LOADER"
check "a view can read the memory cache without an await" \
    'nonisolated static func cachedImage(inMemory url: URL, scope: String) -> NSImage?' "$LOADER"

if [ "$failures" -gt 0 ]; then
    printf '%s hero logo check(s) failed\n' "$failures"
    exit 1
fi
printf 'PASS: the hero logo merge rule and size lookup hold\n'
