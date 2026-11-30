"""Ski buses: a short, hand-curated list of bus connections between ski areas (data/ski_buses.json).

Stops are anchored to lift valley stations by the lift's OSM way id, so they are ordinary network nodes.
Every pair of stops along one direction of a line becomes a "bus" edge: ride time from the timetable,
plus how often the bus runs (the routers add half of that as the expected wait). Bus edges are only
used when the skier turns on "Use ski buses".
"""

from __future__ import annotations

import json
import sys
from collections.abc import Callable
from pathlib import Path
from typing import Any

from .geo import LonLat, polyline_length_m
from .graph import Edge, Network

DEFAULT_PATH = Path(__file__).resolve().parents[1] / "data" / "ski_buses.json"


def load(path: Path = DEFAULT_PATH) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def _warn(message: str) -> None:
    print(f"WARNING: {message}", file=sys.stderr)


def add_ski_buses(net: Network, config: dict[str, Any], warn: Callable[[str], None] = _warn) -> int:
    """Adds bus edges to `net` and returns how many. Stops whose lift is missing are skipped with a warning."""
    bottoms = {e.osm_id: e.frm for e in net.edges if e.kind == "lift" and not e.descent and e.osm_id is not None}
    stops: dict[str, tuple[int, str]] = {}
    for stop_id, stop in config["stops"].items():
        node = bottoms.get(stop["liftBottom"])
        if node is None:
            warn(f"ski bus stop {stop_id!r}: lift {stop['liftBottom']} is not in the network, stop skipped")
            continue
        stops[stop_id] = (node, stop["name"])

    added = 0
    for line in config["lines"]:
        via: dict[str, list[list[float]]] = line.get("via", {})
        interval_s = float(line["intervalMin"]) * 60.0
        for direction in line["directions"]:
            seq = [(sid, m) for sid, m in zip(direction["stops"], direction["minutes"], strict=True) if sid in stops]
            for i in range(len(seq)):
                for j in range(i + 1, len(seq)):
                    coords: list[LonLat] = [net.nodes[stops[seq[i][0]][0]]]
                    for k in range(i, j):
                        a, b = seq[k][0], seq[k + 1][0]
                        coords += [(lon, lat) for lon, lat in via.get(f"{a}>{b}", [])]
                        coords.append(net.nodes[stops[b][0]])
                    (a, start), (b, end) = seq[i], seq[j]
                    net.edges.append(
                        Edge(
                            id=f"b{line['id']}:{a}-{b}",
                            kind="bus",
                            frm=stops[a][0],
                            to=stops[b][0],
                            coords=coords,
                            length_m=round(polyline_length_m(coords), 1),
                            name=line["name"],
                            duration_s=float(end - start) * 60.0,
                            interval_s=interval_s,
                            note=line.get("note"),
                            from_stop=stops[a][1],
                            to_stop=stops[b][1],
                        )
                    )
                    added += 1
    return added
