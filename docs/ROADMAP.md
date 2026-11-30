# Roadmap

## v0.1 (this version)
- [x] OpenStreetMap → routable network pipeline with snapping, junction splitting and quality report
- [x] Fastest-route planning with stops, difficulty limit, pace, no-drag-lift option, avoid list
- [x] Readable step list (lifts, merged run segments, walks) and plain-text sharing
- [x] Saved routes (offline, JSON), edit/rename/delete
- [x] Follow mode: GPS step detection robust to lifts next to runs and GPS gaps, off-route warning, background
      guidance with notifications, manual Next/Back
- [x] Offline background maps per ski area within OpenFreeMap limits
- [x] CI on macOS runners with screenshots, TestFlight via fastlane, monthly data refresh
- [x] Web planner (PWA): plan, save offline, share links that open in the browser or the iPhone app

## Next, roughly by value
1. **Ski buses**: some links need a bus (e.g. Canazei ↔ Campitello for Col Rodella); add them as a step type
1. **Universal links**: host `apple-app-site-association` with the web planner so web links open the iPhone app
   directly (needs the Associated Domains capability)
1. **Field feedback fixes** from the first day on snow (snapping radii, unnamed connectors, timings)
2. **GPX recording + replay tests**: record real days, replay them through `GuidanceEngine` in tests
3. **Vertical metres & elevation profile** per route (DEM in the pipeline)
4. **Classic tours as presets**: Sella Ronda (both directions), Great War Tour, Giro dei Rifugi, as editable routes
5. **Live Activity + Apple Watch**: next step on the lock screen and wrist
6. **Huts & lunch stops** (rifugi from OSM) as waypoints with opening info
7. **iCloud sync** (SwiftData + CloudKit) and **share a route as a link** to friends with the app
8. **Lift status**: only if an official, permitted data source is available; otherwise keep the safety note
9. **German and Italian localization**, Dynamic Type and VoiceOver pass
10. **Mid-stations** on lifts (getting on/off halfway)
