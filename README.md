# Dolo Routes ⛷️

Plan, save and follow ski routes across the Dolomites on your iPhone.

- **Plan on the map.** Tap a lift or run to start, tap more stops, and the app fills in the lifts and runs in between (fastest route, respecting your limits: blue only / up to red / up to black, pace, no drag lifts, avoid specific lifts or runs).
- **A route list you can follow.** Each route becomes a short list: *Ride Ciampinoi (gondola) → Ski Saslong (black) → Walk 120 m to Sochers…* with times and distances.
- **Follow it on the mountain.** A big "next step" card, the map following you, and steps that tick off automatically from GPS, including with the phone locked in your pocket. Manual Next/Back for when GPS is unreliable.
- **Works without signal.** Lifts, runs, routing and saved routes are bundled in the app; background maps can be downloaded per ski area.
- **Web planner for everyone else.** Plan on a laptop or any phone (Android too), pick a step in the route to see that lift or run highlighted on the map, save routes in the browser (works offline once loaded; when online it always loads the latest ski data, and an open planner tells you when newer data is out), and share a link that opens the route in the browser or straight in the iPhone app.

> The app doesn't know which lifts or runs are open today. Follow signage and the ski patrol.

## How it works

```
OpenStreetMap ──Overpass──▶ tools/skidata (Python) ──▶ dolomites.json (bundled)
                             • lifts bottom→top, runs downhill            │
                             • split at junctions, snap stations          ▼
                             • offline regions sized for tile limits   SkiCore (Swift package)
                                                                         • RoutePlanner (Dijkstra + preferences)
                                                                         • RouteStepBuilder (readable steps)
                                                                         • GuidanceEngine (GPS → current step)
                                                                         • RouteFileStore (saved routes)
                                                                               │
                                                     App (SwiftUI + MapLibre) ◀┘
                                                     Plan · Routes · Follow · Offline maps

dolomites.json ──▶ web/ (React + MapLibre GL, TypeScript port of the routing core)
                   plan · save offline (PWA) · share links ──doloroutes://──▶ iPhone app
```

- **Data**: lifts (`aerialway=*`) and downhill pistes (`piste:type=downhill`) from OpenStreetMap, refreshed monthly by a GitHub Action. The ski network is small enough (a few MB) to ship inside the app. Ready-made tours (both Sella Ronda directions and the Lagazuoi tour) load as editable routes, and the same tours are planned on every new dataset: the monthly refresh only publishes data that still routes them without detours. Optional ski buses (off by default) join ski areas you can't ski between, e.g. Val di Fassa ski bus 1 to Catinaccio, Cortina S34 between Faloria and Tofana, and the Armentarola–Falzarego shuttle back up to Lagazuoi. They come from a small hand-curated file (`tools/skidata/data/ski_buses.json`) with typical ride times; the app always says to check the timetable. Villages, mountain passes and huts (rifugi and mountain restaurants within 150 m of a run or lift) come from OpenStreetMap too; search finds them by their German, Italian or Ladin name, and a hut makes a lunch stop: the route goes to the lift station or point on the run next to it. Runs are skied in the direction they are drawn; when a mapped piste route such as the green Sella Ronda clearly skis an untagged run the other way (Città dei Sassi towards Passo Sella), that direction is added as well.
- **Three implementations, one answer**: the router exists in Python (reference), Swift (app) and TypeScript (web). Shared golden fixtures make all three return identical routes, and route links encode byte-for-byte the same in all three.
- **Routing**: costs are expected seconds (lift ride + typical queue, run length ÷ speed for its difficulty and your pace, short walks between features). The Python pipeline contains a reference router; golden fixtures make sure the Swift planner gives identical answers.
- **Map**: [MapLibre Native](https://maplibre.org) with free [OpenFreeMap](https://openfreemap.org) vector tiles (no API key). Any MapLibre style URL works (e.g. a topo style with your own key).
- **Tooling**: Swift 6, SwiftUI, iOS 18+, XcodeGen, Swift Testing, fastlane, GitHub Actions (macOS runners). No Mac needed day to day; see below.

## Getting started

You don't need a Mac. GitHub's cloud Macs build, test and upload the app; you install it with TestFlight.

1. Follow **[docs/SETUP.md](docs/SETUP.md)** once (Apple Developer account, API key, GitHub secrets). About an hour.
2. Run the **Refresh ski data** workflow, then the **TestFlight** workflow.
3. Install from the TestFlight app on your iPhone.

Developing with Claude: **[docs/BUILDING_WITH_CLAUDE.md](docs/BUILDING_WITH_CLAUDE.md)**. Next ideas: **[docs/ROADMAP.md](docs/ROADMAP.md)**.

## Repository

| Path | |
|---|---|
| `App/` | SwiftUI app (Plan, Routes, Follow, Settings/Offline maps), UI tests |
| `Packages/SkiCore/` | Platform-independent model, routing, guidance, persistence + tests |
| `tools/skidata/` | OpenStreetMap → ski network pipeline, reference router, tests |
| `web/` | Web planner: Vite + React + TypeScript, MapLibre GL, offline service worker, Vitest + Playwright |
| `project.yml` | XcodeGen spec (the `.xcodeproj` is generated) |
| `fastlane/`, `.github/workflows/` | TestFlight delivery, CI, monthly data refresh |
| `CLAUDE.md`, `.claude/skills/` | Project memory and workflows for Claude Code |

```
make test-data   # Python pipeline tests (any OS)
make test-core   # Swift routing/guidance tests (macOS)
make ui-test     # build + UI smoke test + screenshots (macOS)
make web-test    # web planner: typecheck, unit/contract tests, Chrome end-to-end tests
make web-dev     # web planner dev server on http://localhost:5173
```

## Data & licenses

- Lift and piste data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), ODbL 1.0. Coverage is community-maintained. If something is missing, fix it on OpenStreetMap and it arrives with the next monthly refresh.
- Map tiles: OpenFreeMap / OpenMapTiles, © OpenStreetMap contributors. Offline downloads stay within OpenFreeMap's limits (≤ 3,000 tiles and ≤ 50 MB per user-started download).
- MapLibre Native: BSD 2-Clause.
- Not affiliated with Dolomiti Superski or any lift operator.
