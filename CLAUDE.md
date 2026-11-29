# Dolo Routes: notes for Claude

iPhone app to plan ski routes in the Dolomites on a map (lifts + runs), save them, and follow
them step by step on the mountain. Private app shipped to the owner and friends via TestFlight.

## Layout

| Path | What | Verify with |
|---|---|---|
| `tools/skidata/` | Python 3 (stdlib only) pipeline: OpenStreetMap via Overpass → routable network JSON (`App/Resources/SkiData/dolomites.json`). Also the **reference router** (`skidata/routing.py`). | `make test-data` (any OS) |
| `Packages/SkiCore/` | Pure Swift 6 package: model + decoding, `CostModel`, `RoutePlanner` (Dijkstra), `RouteStepBuilder`, `GuidanceEngine`, `RouteFileStore`. No UIKit / MapLibre / CoreLocation. | `swift test --package-path Packages/SkiCore` (macOS CI) |
| `App/` | SwiftUI app, iOS 18+, Swift 6, **MainActor default isolation**. MapLibre map lives in `App/Sources/Map/SkiMapView.swift`. | CI job `app` (build + UI test + screenshots) |
| `project.yml` | XcodeGen spec. `DoloRoutes.xcodeproj` is generated: never edit or commit it. | `xcodegen generate` |
| `fastlane/`, `.github/workflows/` | CI, TestFlight upload, monthly data refresh. | GitHub Actions |

## The owner has no Mac

- Don't assume Xcode is available. Verify Swift changes by pushing a branch and reading CI:
  `gh run watch`, then `gh run view <id> --log-failed` on failure.
- UI changes: the `app` job uploads simulator screenshots as the `screenshots` artifact.
  `gh run download <id> -n screenshots -D /tmp/shots`, then look at the PNGs before claiming a UI change works.
- Python tests run anywhere: `make test-data`.

## Contracts: keep these in sync

- **Dataset schema**: `tools/skidata/skidata/export.py` ↔ `SkiCore/SkiNetwork.swift` (`DatasetDTO`).
  Breaking change → bump `schema` on both sides.
- **Cost model**: `routing.py` ↔ `CostModel.swift`. After changing either, run `make fixtures` and commit the
  regenerated files; `PlannerTests.matchesPythonReferenceRoutes` fails if the two routers disagree.
- Test fixtures (`Packages/SkiCore/Tests/SkiCoreTests/Fixtures/`) are pipeline output: regenerate, don't hand-edit.

## Rules

- Logic goes in SkiCore with Swift Testing tests (write the test first). Views stay thin.
- Swift 6 strict concurrency. App target is MainActor by default; MapLibre is imported `@preconcurrency`.
- No new dependencies without asking. MapLibre is the only third-party runtime dependency.
- Be a good citizen of free services: Overpass at most monthly; offline map downloads ≤ 3,000 tiles and
  ≤ 50 MB per region (OpenFreeMap terms), enforced by `regions.py` and `OfflineMapStore`.
- Safety: the app does not know live lift/run status or closures. Never write copy that implies it does.
- Never commit secrets (`*.p8`, certificates, profiles). Signing is handled by fastlane match in CI.
- Keep `README.md`, `docs/`, and this file current when behaviour or workflow changes.

## Commands

```
make test-data      # pipeline tests (Python)
make fixtures       # regenerate shared Python/Swift fixtures
make data           # rebuild Dolomites dataset (needs internet; CI does this monthly)
make test-core      # SkiCore tests (macOS / Swift 6)
make ui-test        # macOS: build + UI smoke test + screenshots
```

Release to TestFlight: push a tag `vX.Y.Z`, or run the **TestFlight** workflow (see `/ship-testflight`).
