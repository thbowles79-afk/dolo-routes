"""Places to search for: villages, mountain passes and huts (rifugi and mountain restaurants).

``attach(data)`` runs before the network is built. It keeps only the huts that sit on the ski network
(a restaurant in a village centre is not a lunch stop on the pistes) and gives every place an anchor:
the OSM node of a lift station or run vertex the apps can route to. ``build_network`` splits runs at
the anchors, so a hut half-way down a long run becomes a real stop.

``export(net, places)`` lists the places whose anchor made it into the routable network.
"""

from __future__ import annotations

import math
import re
import unicodedata

from .geo import GridIndex, LonLat, haversine_m
from .graph import Network
from .osm import OsmSkiData, Place

HUT_NEAR_PISTE_M = 150.0  # huts further than this from every run and lift are not on the pistes
HUT_IN_VILLAGE_M = 500.0  # restaurants this close to a village centre are village restaurants
HUT_ANCHOR_M = 400.0  # nearest run vertex or lift station
PASS_ANCHOR_M = 600.0
VILLAGE_ANCHOR_M = 1500.0  # villages and towns are reached at a lift's valley station
HAMLET_ANCHOR_M = 600.0  # a hamlet only counts if the lift is right there (Armentarola, Plan de Gralba)
DUPLICATE_M = 300.0
SAMPLE_M = 40.0  # same name and kind this close together = one place mapped twice
KIND_ORDER = {"village": 0, "pass": 1, "hut": 2}


def _fold(s: str) -> str:
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", " ", s).strip()


def _segment_distance_m(p: LonLat, a: LonLat, b: LonLat) -> float:
    """Distance from p to the segment a-b (equirectangular, fine at these scales)."""
    kx = 111_195.0 * math.cos(math.radians(p[1]))
    ky = 111_195.0
    ax, ay = (a[0] - p[0]) * kx, (a[1] - p[1]) * ky
    bx, by = (b[0] - p[0]) * kx, (b[1] - p[1]) * ky
    dx, dy = bx - ax, by - ay
    seg2 = dx * dx + dy * dy
    t = 0.0 if seg2 == 0 else max(0.0, min(1.0, -(ax * dx + ay * dy) / seg2))
    return math.hypot(ax + t * dx, ay + t * dy)


def attach(data: OsmSkiData) -> None:
    """Keep the places worth searching for and set ``place.node`` on each; drops the rest from ``data.places``."""
    # Points every SAMPLE_M along every lift, run and connection, each pointing at its segment.
    segments = GridIndex(cell_m=200.0)
    for way in (*data.lifts, *data.runs, *data.connections):
        for a, b in zip(way.coords, way.coords[1:]):
            steps = max(1, math.ceil(haversine_m(a, b) / SAMPLE_M))
            for i in range(steps + 1):
                t = i / steps
                segments.insert((a[0] + t * (b[0] - a[0]), a[1] + t * (b[1] - a[1])), (a, b))

    def near_piste(p: LonLat) -> bool:
        candidates = segments.query(p, HUT_NEAR_PISTE_M + SAMPLE_M)
        return any(_segment_distance_m(p, a, b) <= HUT_NEAR_PISTE_M for _, (a, b) in candidates)

    # Where people can be dropped off: lift stations (either end) and any vertex of a run or connection.
    stations = GridIndex(cell_m=200.0)
    bottoms = GridIndex(cell_m=500.0)
    for lift in data.lifts:
        stations.insert(lift.coords[0], lift.nodes[0])
        stations.insert(lift.coords[-1], lift.nodes[-1])
        bottoms.insert(lift.coords[0], lift.nodes[0])
    for way in (*data.runs, *data.connections):
        for nid, c in zip(way.nodes, way.coords):
            stations.insert(c, nid)

    village_index = GridIndex(cell_m=250.0)
    for p in data.places:
        if p.tag in ("town", "village"):  # restaurants in a hamlet by the pistes are still huts
            village_index.insert((p.lon, p.lat), p)

    kept: list[Place] = []
    seen = GridIndex(cell_m=150.0)
    for place in sorted(data.places, key=lambda p: (KIND_ORDER[p.kind], p.id)):
        pt = (place.lon, place.lat)
        if place.kind == "hut":
            if not near_piste(pt):
                continue
            if place.tag != "alpine_hut" and village_index.query(pt, HUT_IN_VILLAGE_M):
                continue
            found = stations.query(pt, HUT_ANCHOR_M)
        elif place.kind == "pass":
            found = stations.query(pt, PASS_ANCHOR_M)
        else:
            found = bottoms.query(pt, HAMLET_ANCHOR_M if place.tag == "hamlet" else VILLAGE_ANCHOR_M)
        if not found:
            continue
        key = (place.kind, _fold(place.name))
        if any(other == key for _, other in seen.query(pt, DUPLICATE_M)):
            continue
        seen.insert(pt, key)
        place.node = found[0][1]
        kept.append(place)
    data.places = kept


def export(net: Network, places: list[Place]) -> list[dict]:
    """Places as the apps read them (the dataset's optional ``places`` key), sorted by kind and name."""
    area_of: dict[int, str] = {}
    for e in net.edges:
        if e.area and e.kind in ("lift", "run"):
            area_of.setdefault(e.frm, e.area)
            area_of.setdefault(e.to, e.area)
    touched = {e.frm for e in net.edges if e.kind != "bus"} | {e.to for e in net.edges if e.kind != "bus"}
    out = []
    for p in sorted(places, key=lambda p: (KIND_ORDER[p.kind], _fold(p.name), p.id)):
        if p.node is None or p.node not in touched:
            continue
        d: dict = {"id": p.id, "name": p.name, "kind": p.kind, "lon": p.lon, "lat": p.lat, "node": p.node}
        if p.node in area_of:
            d["area"] = area_of[p.node]
        if p.aliases:
            d["aliases"] = p.aliases
        out.append(d)
    return out
