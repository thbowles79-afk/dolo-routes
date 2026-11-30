#!/usr/bin/env python3
"""Synthetic "Testberg" resort used by the Python tests AND the Swift SkiCore tests.

`python3 tools/skidata/fixtures.py` regenerates:
  tools/skidata/tests/data/overpass_testberg.json          (fake Overpass response)
  Packages/SkiCore/Tests/SkiCoreTests/Fixtures/testberg.json (pipeline output = app dataset format)
  Packages/SkiCore/Tests/SkiCoreTests/Fixtures/golden_routes.json (reference routes)

Layout (not to scale):

            31 (Upper Chair top)
           /  \\  R4 Upper Bowl (easy) back to 30, R5 Valley Run (red) to the valley
     L2   /    \\
         30 ---- R3 Panorama (red) ---- 2 (Valley Gondola top)
                                       /|\\
                       R1 Easy Home   / | \\  R2 Black Wall (black, via relation name)
                       (blue, detour)/  |L1
                                    12  1 (valley) -- D1 Kids T-bar 70->71, R6 Kids slope

Ski bus "Testberg shuttle": valley (1, Valley Gondola) <-> Upper Chair bottom (30), every 20 min.

Places: village Testdorf (by the valley station), pass Testjoch (by the Upper Chair), hut Baita Testa half-way
down Panorama (so Panorama is split at node 41) and the Gipfelstube restaurant at the top. The pizzeria in the
village, a far-away restaurant and a second Baita Testa node must be left out.
"""

from __future__ import annotations

import base64
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

from skidata import buses, osm, places, tours  # noqa: E402
from skidata.export import to_dataset, write_json  # noqa: E402
from skidata.graph import build_network, quality_report  # noqa: E402
from skidata.regions import build_regions  # noqa: E402
from skidata.routing import Preferences, plan, route_seconds  # noqa: E402

REPO = HERE.parents[1]
OVERPASS_FIXTURE = HERE / "tests" / "data" / "overpass_testberg.json"
SWIFT_FIXTURES = REPO / "Packages" / "SkiCore" / "Tests" / "SkiCoreTests" / "Fixtures"
BBOX = (11.79, 46.49, 11.83, 46.52)

NODES: dict[int, tuple[float, float]] = {
    # Valley Gondola
    1: (11.8000, 46.5000),
    2: (11.8100, 46.5080),
    # R1 Easy Home (long detour east)
    10: (11.8102, 46.5081),
    11: (11.8135, 46.5030),
    12: (11.8001, 46.5002),
    # R2 Black Wall (direct)
    20: (11.8060, 46.5045),
    # R3 Panorama to the Upper Chair
    40: (11.8104, 46.5079),
    41: (11.8118, 46.5083),
    42: (11.8129, 46.5085),
    # Upper Chair
    30: (11.8130, 46.5086),
    31: (11.8200, 46.5150),
    # R4 Upper Bowl
    50: (11.8199, 46.5149),
    51: (11.8160, 46.5110),
    52: (11.8132, 46.5088),
    # R5 Valley Run
    60: (11.8201, 46.5151),
    61: (11.8100, 46.5040),
    62: (11.7999, 46.4999),
    # Kids T-bar + slope
    70: (11.8005, 46.5003),
    71: (11.8030, 46.5020),
    80: (11.8031, 46.5021),
    81: (11.8006, 46.5004),
    # Goods lift (must be ignored) and a piste polygon (must be ignored)
    90: (11.8050, 46.5000),
    91: (11.8060, 46.5010),
    95: (11.8010, 46.5010),
    96: (11.8020, 46.5010),
    97: (11.8020, 46.5020),
    # Gipfelstube restaurant building (a way: its centre counts)
    300: (11.8201, 46.5151),
    301: (11.8203, 46.5151),
    302: (11.8203, 46.5153),
    303: (11.8201, 46.5153),
    # Area outline
    900: (11.7950, 46.4950),
    901: (11.8250, 46.4950),
    902: (11.8250, 46.5200),
    903: (11.7950, 46.5200),
}


def way(wid: int, nodes: list[int], tags: dict[str, str]) -> dict:
    return {
        "type": "way",
        "id": wid,
        "nodes": nodes,
        "geometry": [{"lat": NODES[n][1], "lon": NODES[n][0]} for n in nodes],
        "tags": tags,
    }


def node(nid: int, lonlat: tuple[float, float], tags: dict[str, str]) -> dict:
    return {"type": "node", "id": nid, "lon": lonlat[0], "lat": lonlat[1], "tags": tags}


def overpass_fixture() -> dict:
    elements = [
        way(100, [1, 2], {"aerialway": "gondola", "name": "Valley Gondola", "aerialway:duration": "6"}),
        way(101, [10, 11, 12], {"piste:type": "downhill", "piste:difficulty": "easy", "piste:name": "Easy Home", "piste:ref": "1"}),
        way(102, [10, 20, 12], {"piste:type": "downhill", "piste:difficulty": "advanced"}),
        way(103, [40, 41, 42], {"piste:type": "downhill", "piste:difficulty": "intermediate", "name": "Panorama"}),
        way(104, [30, 31], {"aerialway": "chair_lift", "name": "Upper Chair", "ref": "C2"}),
        way(105, [50, 51, 52], {"piste:type": "downhill", "piste:difficulty": "easy", "piste:name": "Upper Bowl"}),
        way(106, [60, 61, 62], {"piste:type": "downhill", "piste:difficulty": "intermediate", "piste:name": "Valley Run"}),
        way(107, [70, 71], {"aerialway": "t-bar", "name": "Kids T-bar"}),
        way(108, [80, 81], {"piste:type": "downhill", "piste:difficulty": "novice", "piste:name": "Kids slope"}),
        way(111, [90, 91], {"aerialway": "goods"}),
        way(110, [95, 96, 97, 95], {"piste:type": "downhill", "area": "yes", "piste:difficulty": "easy"}),
        way(109, [900, 901, 902, 903, 900], {"landuse": "winter_sports", "name": "Testberg"}),
        way(112, [300, 301, 302, 303, 300], {"building": "yes", "amenity": "restaurant", "name": "Gipfelstube"}),
        node(500, (11.7990, 46.4990), {"place": "village", "name": "Testdorf", "name:it": "Paese di Prova"}),
        node(501, (11.8135, 46.5090), {"mountain_pass": "yes", "natural": "saddle", "name": "Testjoch"}),
        node(502, (11.8119, 46.5085), {"tourism": "alpine_hut", "name": "Baita Testa", "name:de": "Testahütte"}),
        node(503, (11.8120, 46.5086), {"amenity": "restaurant", "name": "Baita  Testa"}),  # mapped twice
        node(504, (11.7985, 46.4992), {"amenity": "restaurant", "name": "Pizzeria Testdorf"}),  # in the village
        node(505, (11.7920, 46.5180), {"amenity": "restaurant", "name": "Fernblick"}),  # nowhere near a piste
        {
            "type": "relation",
            "id": 200,
            "members": [{"type": "way", "ref": 102, "role": ""}],
            "tags": {"type": "route", "route": "piste", "piste:type": "downhill", "name": "Black Wall", "piste:ref": "2"},
        },
    ]
    return {"version": 0.6, "generator": "fixture", "elements": elements}


# Ski buses for Testberg, in the same format as data/ski_buses.json.
TESTBERG_BUSES = {
    "stops": {
        "valley": {"name": "Testberg valley", "liftBottom": 100},
        "upper": {"name": "Upper Chair", "liftBottom": 104},
    },
    "lines": [
        {
            "id": "shuttle",
            "name": "Testberg shuttle",
            "note": "Free with the ski pass",
            "intervalMin": 20,
            "directions": [
                {"stops": ["valley", "upper"], "minutes": [0, 6]},
                {"stops": ["upper", "valley"], "minutes": [0, 5]},
            ],
        }
    ],
}

TESTBERG_TOURS = [
    {
        "id": "testberg-loop",
        "name": "Testberg loop",
        "description": "Valley Gondola, Panorama, Upper Chair and the Valley Run home.",
        "prefs": {"maxDifficulty": "intermediate"},
        "stops": [{"lift": 100}, {"lift": 104}, {"liftBottom": 100}],
    }
]

GOLDEN_CASES = [
    {"name": "black allowed takes the direct black run",
     "waypoints": [{"edge": "l100"}, {"node": 1}], "prefs": {"maxDifficulty": "advanced"}},
    {"name": "blue only takes the easy detour",
     "waypoints": [{"edge": "l100"}, {"node": 1}], "prefs": {"maxDifficulty": "easy"}},
    {"name": "valley to upper chair",
     "waypoints": [{"node": 1}, {"edge": "l104"}], "prefs": {"maxDifficulty": "intermediate"}},
    {"name": "round trip via upper chair back to valley",
     "waypoints": [{"edge": "l100"}, {"edge": "l104"}, {"node": 1}], "prefs": {"maxDifficulty": "intermediate"}},
    {"name": "kids slope needs the t-bar",
     "waypoints": [{"node": 1}, {"edge": "l107"}], "prefs": {"maxDifficulty": "easy"}},
    {"name": "avoiding drag lifts makes the kids slope unreachable",
     "waypoints": [{"node": 1}, {"node": 71}], "prefs": {"maxDifficulty": "easy", "avoidDragLifts": True}},
    {"name": "red not allowed means no way from the upper chair to the valley",
     "waypoints": [{"edge": "l104"}, {"node": 1}], "prefs": {"maxDifficulty": "easy"}},
    {"name": "buses on but the gondola is faster",
     "waypoints": [{"node": 1}, {"edge": "l104"}], "prefs": {"maxDifficulty": "intermediate", "useSkiBuses": True}},
    {"name": "gondola avoided: the shuttle takes you to the upper chair",
     "waypoints": [{"node": 1}, {"edge": "l104"}],
     "prefs": {"maxDifficulty": "intermediate", "useSkiBuses": True, "avoidedEdgeIDs": ["l100"]}},
    {"name": "gondola avoided and buses off: no way up",
     "waypoints": [{"node": 1}, {"edge": "l104"}], "prefs": {"maxDifficulty": "intermediate", "avoidedEdgeIDs": ["l100"]}},
    {"name": "blue only: the shuttle brings you down from the upper chair",
     "waypoints": [{"edge": "l104"}, {"node": 1}], "prefs": {"maxDifficulty": "easy", "useSkiBuses": True}},
]


def build() -> tuple[dict, dict, list[dict]]:
    raw = overpass_fixture()
    data = osm.parse_overpass(raw)
    places.attach(data)
    net = build_network(data)
    regions = build_regions(net, min_lifts=1)
    stats = quality_report(net)
    stats["busEdges"] = buses.add_ski_buses(net, TESTBERG_BUSES)
    dataset = to_dataset(
        net, regions, BBOX, stats, generated_at=datetime(2026, 1, 1, tzinfo=timezone.utc),
        tours=tours.resolve(net, TESTBERG_TOURS), places=places.export(net, data.places),
    )
    golden = []
    for case in GOLDEN_CASES:
        prefs = Preferences.from_json(case["prefs"])
        route = plan(net, case["waypoints"], prefs)
        golden.append({
            **case,
            "expectedEdgeIDs": None if route is None else [net.edges[i].id for i in route],
            "expectedSeconds": None if route is None else round(route_seconds(net, route, prefs), 3),
        })
    return raw, dataset, golden


ROUTE_LINK_PAYLOAD = {
    "v": 1,
    "n": "Testberg loop – über die Panorama",  # non-ASCII on purpose: UTF-8 must survive
    "w": [{"edge": "l100"}, {"edge": "l104"}, {"node": 1}],
    "p": {
        "maxDifficulty": "intermediate",
        "ability": "sporty",
        "avoidDragLifts": True,
        "allowFreeride": False,
        "avoidedEdgeIDs": ["r102:10-12", "l107"],
    },
    "d": "20260101T000000Z",
}
# Same route with ski buses on. "useSkiBuses" is only written when true, so links without buses
# stay exactly as they were before buses existed.
ROUTE_LINK_PAYLOAD_BUSES = {
    **ROUTE_LINK_PAYLOAD,
    "p": {**ROUTE_LINK_PAYLOAD["p"], "useSkiBuses": True},
}


def encode_route_link(payload: dict) -> str:
    """Canonical route-link encoding shared by the web planner (TS) and the iPhone app (Swift)."""
    canonical = dict(payload)
    prefs = {k: v for k, v in payload["p"].items() if not (k == "useSkiBuses" and not v)}
    canonical["p"] = {**prefs, "avoidedEdgeIDs": sorted(payload["p"]["avoidedEdgeIDs"])}
    text = json.dumps(canonical, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return base64.urlsafe_b64encode(text.encode("utf-8")).decode("ascii").rstrip("=")


def route_link_fixture() -> dict:
    return {
        "payload": ROUTE_LINK_PAYLOAD,
        "encoded": encode_route_link(ROUTE_LINK_PAYLOAD),
        "withBuses": {"payload": ROUTE_LINK_PAYLOAD_BUSES, "encoded": encode_route_link(ROUTE_LINK_PAYLOAD_BUSES)},
    }


def main() -> int:
    raw, dataset, golden = build()
    write_json(raw, OVERPASS_FIXTURE, pretty=True)
    write_json(dataset, SWIFT_FIXTURES / "testberg.json", pretty=True)
    write_json({"cases": golden}, SWIFT_FIXTURES / "golden_routes.json", pretty=True)
    write_json(route_link_fixture(), SWIFT_FIXTURES / "route_link.json", pretty=True)
    print(json.dumps([(g["name"], g["expectedEdgeIDs"]) for g in golden], indent=1))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
