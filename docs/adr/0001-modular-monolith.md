# ADR-0001: Modular monolith, extract before adding

## Status

Accepted

## Context

Xtream Player is one macOS app for one user-machine, built with the Command
Line Tools (no Xcode project) and distributed as an ad-hoc-signed DMG. Early
on, all orchestration — session, catalog loading, search, EPG, TMDb and
subtitle enrichment, playback, navigation — accumulated in `AppState`
(about 5,100 lines), with views reading it through more than 480 `state.`
references. That made features fast to add, but every change touched one file,
invalidated most of the UI, and made pure logic hard to test.

The product has no backend, no accounts of its own, and no scaling pressure
beyond large provider catalogs (tens of thousands of titles). The constraints
that actually matter are: keep playback smooth, keep the CLI-only build working,
and never leak credentials or mix one source's cached data into another.

## Decision

Stay a **modular monolith**: one app target, folders by responsibility
(`App`, `Models`, `Services`, `State`, `Storage`, `Views`). Boundaries are
types, not processes or targets.

New cross-cutting logic goes into its own store or service first; `AppState`
composes it and forwards the published changes so existing views keep working:

- `EPGStore` owns feed list, time anchors, download/cache lifecycle and
  channel matching. `AppState` forwards `epgGuide`, `epgLoading`, etc.
- `TMDbMetadataEnricher` owns the network side of series enrichment (resolve →
  season → rating); the caller keeps cache persistence and published state.
- Playback types are split by job: engine picker, subtitle style, player model,
  video surfaces.

`AppState` is now a composition root and navigation owner, not the place new
domains land.

## Consequences

Easier:

- EPG loading, matching and time alignment can be reasoned about and tested
  without touching catalog or playback code.
- The same pattern applies next to catalog queries and metadata passes without
  a UI rewrite.
- The CLT-only `swiftc` build keeps working; nothing new to install.

Harder / accepted costs:

- Two layers coexist during the transition: stores own state, `AppState`
  forwards it. Forgetting to forward a change is a possible bug class until
  views observe stores directly.
- Compile time stays "compile everything" until a package target exists; that
  trade is accepted while the maintainer count is one.

## Alternatives considered

- **SPM multi-target split** (Catalog / Playback / Metadata targets): real
  module boundaries and incremental builds, but VLCKit embedding through SPM is
  fiddly and it breaks the no-Xcode promise. Revisit only if compile time or
  contributor count actually hurts.
- **Microservices / backend**: there is nothing to scale and nowhere to put
  credentials more safely than the local Keychain. Rejected.
