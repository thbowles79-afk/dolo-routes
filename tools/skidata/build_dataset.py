#!/usr/bin/env python3
"""Build the bundled Dolomites ski network from OpenStreetMap.

Usage:
  python3 tools/skidata/build_dataset.py                       # fetch from Overpass, write app dataset
  python3 tools/skidata/build_dataset.py --input cache.json    # reuse a saved Overpass response
  python3 tools/skidata/build_dataset.py --save-raw raw.json   # keep the raw response for debugging

Runs in CI (GitHub Actions) because it needs internet access. Please run it rarely
(monthly is plenty): Overpass is a free community service.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from skidata import buses, osm, places, tours  # noqa: E402
from skidata.export import to_dataset, write_json  # noqa: E402
from skidata.graph import build_network, quality_report  # noqa: E402
from skidata.regions import build_regions  # noqa: E402

# Dolomiti Superski and neighbours: Kronplatz & Gitschberg (north) to San Martino (south),
# Obereggen / Val di Fiemme (west) to Sexten / Cortina (east). (west, south, east, north)
DOLOMITES_BBOX = (11.40, 46.20, 12.50, 46.88)
REPO = Path(__file__).resolve().parents[2]
DEFAULT_OUT = REPO / "App" / "Resources" / "SkiData" / "dolomites.json"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bbox", type=float, nargs=4, metavar=("W", "S", "E", "N"), default=DOLOMITES_BBOX)
    ap.add_argument("--input", type=Path, help="Saved Overpass JSON instead of fetching")
    ap.add_argument("--save-raw", type=Path, help="Write the raw Overpass response here")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    ap.add_argument("--min-lifts", type=int, default=150, help="Fail if fewer lifts are found (sanity check)")
    ap.add_argument("--pretty", action="store_true")
    args = ap.parse_args(argv)

    bbox = tuple(args.bbox)
    if args.input:
        raw = json.loads(args.input.read_text(encoding="utf-8"))
    else:
        print(f"Querying Overpass for bbox {bbox} …", file=sys.stderr)
        raw = osm.fetch_overpass(bbox)
        if args.save_raw:
            args.save_raw.write_text(json.dumps(raw), encoding="utf-8")

    data = osm.parse_overpass(raw)
    places.attach(data)
    net = build_network(data)
    regions = build_regions(net)
    stats = quality_report(net)
    print(json.dumps(stats, indent=2), file=sys.stderr)

    if stats["lifts"] < args.min_lifts:
        print(f"ERROR: only {stats['lifts']} lifts found (< {args.min_lifts}); refusing to overwrite dataset.", file=sys.stderr)
        return 2
    if stats["lifts"] and stats["liftsInLoopsShare"] < 0.5:
        print("WARNING: fewer than half of the lifts are reachable in loops; check snapping radii.", file=sys.stderr)

    # After regions and stats, so ski buses change neither the offline map areas nor the loop statistics.
    stats["busEdges"] = buses.add_ski_buses(net, buses.load())
    ready_made = []
    for tour in tours.load():
        try:
            ready_made += tours.resolve(net, [tour])
        except tours.TourError as err:
            print(f"WARNING: {err}; tour left out (the classic-route checks will fail)", file=sys.stderr)

    searchable = places.export(net, data.places)
    stats["places"] = len(searchable)
    write_json(to_dataset(net, regions, bbox, stats, tours=ready_made, places=searchable), args.out, pretty=args.pretty)
    size_mb = args.out.stat().st_size / 1_000_000
    print(f"Wrote {args.out} ({size_mb:.1f} MB, {len(net.edges)} edges, {len(regions)} offline regions)", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
