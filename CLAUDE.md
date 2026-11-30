# Dolo Routes: notes for Claude

iPhone app to plan ski routes in the Dolomites on a map (lifts + runs), save them, and follow
them step by step on the mountain. Private app shipped to the owner and friends via TestFlight.

## Layout

| Path | What | Verify with |
|---|---|---|
| `tools/skidata/` | Python 3 (stdlib only) pipeline: OpenStreetMap via Overpass → routable network JSON (`App/Resources/SkiData/dolomites.json`). Also the **reference router** (`skidata/routing.py`). | `make test-data` (any OS) |
| `Packages/SkiCore/` | Pure Swift 6 package: model + decoding, `CostModel`, `RoutePlanner` (Dijkstra), `RouteStepBuilder`, `GuidanceEngine`, `RouteFileStore`. No UIKit / MapLibre / CoreLocation. | `swift test --package-path Packages/SkiCore` (macOS CI) |
| `App/` | SwiftUI app, iOS 18+, Swift 6, **MainActor default isolation**. MapLibre map lives in `App/Sources/Map/SkiMapView.swift`. | CI job `app` on two Macs (Apple silicon + Intel), summarised by `iPhone checks` |
| `web/` | Web planner: Vite + React 19 + TypeScript (strict), MapLibre GL JS. `src/core/` is a dependency-free TS port of the routing core; `src/ui`, `src/map` the UI; `scripts/sw-template.js` the offline service worker (ski data `data/*.json` is network-first so deploys show up; `data/version.json` lets an open page offer a reload). | `make web-test` (any OS, runs here too) |
| `project.yml` | XcodeGen spec. `DoloRoutes.xcodeproj` is generated: never edit or commit it. | `xcodegen generate` |
| `fastlane/`, `.github/workflows/` | CI, TestFlight upload, monthly data refresh. | GitHub Actions |

## The owner has no Mac

- Don't assume Xcode is available. Verify Swift changes by pushing a branch and reading CI:
  `gh run watch`, then `gh run view <id> --log-failed` on failure.
- iPhone checks run on `macos-26` and `macos-26-intel` side by side, because GitHub's Mac pools sometimes have no free
  machine for hours. The `iPhone checks` job passes when at least one ran everything and none failed.
- UI changes: each `app` job uploads simulator screenshots as `screenshots-<runner>`. Inside a Claude cloud
  session artifact downloads are blocked (storage host not allowed); ask the owner to open the run page, or rely
  on the UI test log (`gh run view <id> --log-failed`).
- Data debugging without hammering Overpass: run the **Refresh ski data** workflow with `keep_raw` on a branch,
  pull `debug/overpass-raw.json.gz`, then iterate locally with `build_dataset.py --input`. Don't merge `debug/`.
- Python tests run anywhere: `make test-data`. The web planner is fully testable without a Mac: `make web-test` runs the
  typecheck, unit/contract tests and Playwright end-to-end tests in Chrome, and saves screenshots in
  `web/test-results/screens/`. Look at them after UI changes.

## Contracts: keep these in sync

- **Dataset schema** (now 2): `tools/skidata/skidata/export.py` ↔ `SkiCore/SkiNetwork.swift` (`DatasetDTO`) ↔
  `web/src/core/network.ts`. Breaking change → bump `schema` on all sides.
- **Cost model**: `routing.py` ↔ `CostModel.swift`. After changing either, run `make fixtures` and commit the
  regenerated files; `PlannerTests.matchesPythonReferenceRoutes` fails if the two routers disagree.
- **Web core**: `web/src/core/` mirrors SkiCore (cost model, planner, step text, formatting). `core.test.ts` runs the same
  golden routes; keep step wording identical to `RouteStepBuilder` in Swift.
- **Route links**: `RouteLink.swift` ↔ `web/src/core/routeLink.ts` ↔ `fixtures.py` (`route_link.json`). Canonical JSON with
  sorted keys, base64url without padding; all three test suites assert byte-for-byte equality. Bump `v` for changes.
- **Two-way lifts**: gondolas and cable cars also get a `descent` edge (`l<id>-down`, +300 s penalty) in all three routers;
  map layers and search hide descent edges.
- **Ski buses**: hand-curated in `tools/skidata/data/ski_buses.json` (stops = lift valley stations by OSM way id;
  typical ride minutes + interval; sources). `buses.py` adds a `bus` edge per stop pair (`b<line>:<from>-<to>`) after
  regions and stats, so buses never change offline areas or loop stats. Cost = ride + interval/2, only when
  `useSkiBuses` is on (off by default; route links write the key only when true). Step text "Take … to …" is identical in
  Swift and TS and always ends with "check the timetable". Search, map taps and stop names ignore bus edges.
  Re-check the file against its sources every season.
- **Ready-made tours & classic-route checks**: `tools/skidata/data/tours.json` (stops = lifts by OSM way id; `check` bounds
  in minutes). `tours.py` resolves them into the dataset's optional `tours` key as route-link waypoints; both apps list them
  when no route is planned and load one with `prefsForTour` / `RoutePreferences.applying` (raise limits, never lower).
  `test_classic_route_still_works` plans every tour on the real data; the monthly refresh runs the tests before it commits,
  so a broken classic route keeps the old data. Add a tour there when you fix a reported routing bug.
- **Places** (villages, passes, huts): from the same Overpass query. `places.attach` keeps huts within 150 m of a run or
  lift (restaurants also ≥ 500 m from a village centre) and gives each place a `node` (huts/passes: nearest lift station
  or run vertex; villages: a lift's valley station); `build_network` splits runs there. Exported as the optional
  `places` key (no schema bump). Search ranks them with lifts and runs (`searchAll` in Swift, `search` in TS); a hut or
  pass names a stop at its node (`landmarkAt` / `landmark(at:)`), a village never does.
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
make web-dev        # web planner dev server
make web-test       # web planner: typecheck + Vitest + Playwright (needs Google Chrome)
```

Release to TestFlight: push a tag `vX.Y.Z`, or run the **TestFlight** workflow (see `/ship-testflight`).
