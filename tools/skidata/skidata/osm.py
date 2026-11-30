"""Fetch and parse OpenStreetMap ski data (lifts, downhill pistes, ski areas, places to search for) via Overpass."""

from __future__ import annotations

import json
import re
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from typing import Any

from .geo import BBox, LonLat

LIFT_TYPES = {
    "cable_car",
    "gondola",
    "mixed_lift",
    "chair_lift",
    "drag_lift",
    "t-bar",
    "j-bar",
    "platter",
    "rope_tow",
    "magic_carpet",
}
DIFFICULTIES = ("novice", "easy", "intermediate", "advanced", "expert", "freeride")
_INACTIVE_KEYS = ("disused", "abandoned", "construction", "proposed", "razed")

OVERPASS_ENDPOINTS = (
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
)
USER_AGENT = "DoloRoutes-skidata/1.0 (personal ski route planner; https://github.com/)"


@dataclass
class Way:
    id: int
    nodes: list[int]
    coords: list[LonLat]
    tags: dict[str, str]


@dataclass
class Area:
    id: str
    name: str
    rings: list[list[LonLat]]


@dataclass
class Place:
    """Something to search for: a village, a mountain pass, or a hut or restaurant (kept only near the pistes)."""
    id: str  # "n123" or "w456"
    name: str
    kind: str  # "village" | "pass" | "hut"
    lon: float
    lat: float
    aliases: list[str] = field(default_factory=list)  # other-language names, for search
    tag: str = ""  # the OSM value it came from: town, village, hamlet, pass, alpine_hut, restaurant, bar, cafe
    node: int | None = None  # OSM node of the lift station or run vertex it is reached by (places.attach)


@dataclass
class OsmSkiData:
    lifts: list[Way] = field(default_factory=list)
    runs: list[Way] = field(default_factory=list)
    connections: list[Way] = field(default_factory=list)  # piste:type=connection (walk/skate links)
    areas: list[Area] = field(default_factory=list)
    # Runs without a oneway tag that an ordered piste route skis against the drawing direction
    # (see _runs_skied_backwards); the graph adds them in both directions.
    two_way_runs: set[int] = field(default_factory=set)
    places: list[Place] = field(default_factory=list)


def overpass_query(bbox: BBox, timeout_s: int = 300) -> str:
    w, s, e, n = bbox
    b = f"{s},{w},{n},{e}"
    lift_re = "|".join(sorted(LIFT_TYPES))
    return f"""
[out:json][timeout:{timeout_s}];
(
  way["aerialway"~"^({lift_re})$"]({b});
  way["piste:type"="downhill"]({b});
  way["piste:type"="connection"]({b});
  relation["piste:type"="downhill"]({b});
  way["landuse"="winter_sports"]({b});
  relation["landuse"="winter_sports"]({b});
  node["place"~"^(town|village|hamlet)$"]["name"]({b});
  node["mountain_pass"="yes"]["name"]({b});
  nwr["tourism"="alpine_hut"]["name"]({b});
  nwr["amenity"~"^(restaurant|bar|cafe)$"]["name"]({b});
);
out body geom;
""".strip()


def fetch_overpass(bbox: BBox, endpoints: tuple[str, ...] = OVERPASS_ENDPOINTS, retries: int = 3) -> dict[str, Any]:
    """POST the query to Overpass, trying mirrors with backoff. Be gentle: run rarely (e.g. monthly)."""
    body = urllib.parse.urlencode({"data": overpass_query(bbox)}).encode()
    last_err: Exception | None = None
    for attempt in range(retries):
        for url in endpoints:
            req = urllib.request.Request(url, data=body, headers={"User-Agent": USER_AGENT})
            try:
                with urllib.request.urlopen(req, timeout=400) as resp:
                    return json.loads(resp.read().decode("utf-8"))
            except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as err:  # pragma: no cover - network
                last_err = err
        time.sleep(30 * (attempt + 1))  # pragma: no cover - network
    raise RuntimeError(f"Overpass failed on all endpoints: {last_err}")  # pragma: no cover - network


def _is_inactive(tags: dict[str, str]) -> bool:
    if any(tags.get(k) in ("yes", "true") for k in _INACTIVE_KEYS):
        return True
    status = tags.get("piste:status", "") + tags.get("aerialway:status", "")
    return any(s in status for s in ("abandoned", "disused", "closed_permanently"))


def _way_geometry(el: dict[str, Any]) -> tuple[list[int], list[LonLat]] | None:
    nodes = el.get("nodes") or []
    geom = el.get("geometry") or []
    if len(nodes) < 2 or len(nodes) != len(geom):
        return None
    coords = [(round(g["lon"], 7), round(g["lat"], 7)) for g in geom]
    return list(nodes), coords


def _assemble_rings(member_geoms: list[list[LonLat]]) -> list[list[LonLat]]:
    """Join open outer member ways end-to-end into closed rings (best effort)."""
    pending = [g[:] for g in member_geoms if len(g) >= 2]
    rings: list[list[LonLat]] = []
    while pending:
        ring = pending.pop(0)
        changed = True
        while ring[0] != ring[-1] and changed:
            changed = False
            for i, g in enumerate(pending):
                if g[0] == ring[-1]:
                    ring += g[1:]
                elif g[-1] == ring[-1]:
                    ring += list(reversed(g))[1:]
                elif g[-1] == ring[0]:
                    ring = g[:-1] + ring
                elif g[0] == ring[0]:
                    ring = list(reversed(g))[:-1] + ring
                else:
                    continue
                pending.pop(i)
                changed = True
                break
        if len(ring) >= 4:
            rings.append(ring)
    return rings


def parse_overpass(data: dict[str, Any]) -> OsmSkiData:
    out = OsmSkiData()
    run_by_id: dict[int, Way] = {}
    piste_relations: list[dict[str, Any]] = []

    for el in data.get("elements", []):
        tags: dict[str, str] = el.get("tags") or {}
        typ = el.get("type")
        place = _place(el, tags)
        if place is not None:
            out.places.append(place)
        if typ == "way":
            parsed = _way_geometry(el)
            if parsed is None:
                continue
            nodes, coords = parsed
            if tags.get("aerialway") in LIFT_TYPES and not _is_inactive(tags):
                out.lifts.append(Way(el["id"], nodes, coords, dict(tags)))
            elif tags.get("piste:type") == "connection" and not _is_inactive(tags) and tags.get("area") != "yes":
                out.connections.append(Way(el["id"], nodes, coords, dict(tags)))
            elif tags.get("piste:type") == "downhill" and not _is_inactive(tags):
                if tags.get("area") == "yes":
                    continue  # piste polygons are not routable lines
                way = Way(el["id"], nodes, coords, dict(tags))
                out.runs.append(way)
                run_by_id[way.id] = way
            if tags.get("landuse") == "winter_sports" and tags.get("name") and nodes[0] == nodes[-1]:
                out.areas.append(Area(f"w{el['id']}", tags["name"], [coords]))
        elif typ == "relation":
            if tags.get("piste:type") == "downhill":
                piste_relations.append(el)
            if tags.get("landuse") == "winter_sports" and tags.get("name"):
                outers = [
                    [(round(g["lon"], 7), round(g["lat"], 7)) for g in m.get("geometry") or []]
                    for m in el.get("members", [])
                    if m.get("type") == "way" and m.get("role", "outer") in ("outer", "")
                ]
                rings = _assemble_rings(outers)
                if rings:
                    out.areas.append(Area(f"r{el['id']}", tags["name"], rings))

    # Piste route relations often carry the run's name/ref/difficulty instead of the member ways.
    for rel in piste_relations:
        rtags = rel.get("tags") or {}
        inherit = {
            k: v
            for k, v in rtags.items()
            if k in ("name", "piste:name", "ref", "piste:ref", "piste:difficulty", "piste:grooming")
        }
        for m in rel.get("members", []):
            way = run_by_id.get(m.get("ref")) if m.get("type") == "way" else None
            if way is None:
                continue
            for k, v in inherit.items():
                way.tags.setdefault(k, v)

    ways_by_id = {w.id: w for w in (*out.lifts, *out.runs, *out.connections)}
    out.two_way_runs = _runs_skied_backwards(piste_relations, ways_by_id)
    return out


def _route_direction(chain: list[Way | None], i: int) -> int:
    """How an ordered route passes chain[i]: +1 as drawn, -1 backwards, 0 unknown or contradictory.

    Judged from the nodes it shares with the previous and next member.
    """
    way = chain[i]
    if way is None or way.nodes[0] == way.nodes[-1]:
        return 0
    first, last = way.nodes[0], way.nodes[-1]
    votes: set[int] = set()
    for j, enters in ((i - 1, True), (i + 1, False)):
        other = chain[j] if 0 <= j < len(chain) else None
        if other is None:
            continue
        shared = set(other.nodes)
        if (first in shared) == (last in shared):
            continue
        at_first = first in shared
        votes.add(1 if at_first == enters else -1)
    return votes.pop() if len(votes) == 1 else 0


def _direction_is_fixed(way: Way) -> bool:
    """Members only ever used one way: one-way lifts and runs tagged oneway=yes."""
    if "aerialway" in way.tags:
        return not lift_two_way(way.tags)
    return way.tags.get("piste:type") == "downhill" and "yes" in (way.tags.get("oneway"), way.tags.get("piste:oneway"))


def _runs_skied_backwards(relations: list[dict[str, Any]], ways_by_id: dict[int, Way]) -> set[int]:
    """Runs that an ordered piste route (e.g. the green Sella Ronda) skis against their drawing direction.

    Some runs are mapped against the way people ski them (Città dei Sassi towards Passo Sella is a
    track drawn from the pass). We only trust the route's order when the run sits between two members
    whose own direction is fixed and which the route passes the right way round, so a route whose
    members are listed in reverse order is never misread. Runs tagged oneway=yes are left alone.
    """
    found: set[int] = set()
    for rel in relations:
        if (rel.get("tags") or {}).get("type") != "route":
            continue
        chain = [ways_by_id.get(m.get("ref")) if m.get("type") == "way" else None for m in rel.get("members", [])]
        for i in range(1, len(chain) - 1):
            way = chain[i]
            if way is None or way.tags.get("piste:type") != "downhill" or "aerialway" in way.tags:
                continue
            if way.tags.get("oneway") or way.tags.get("piste:oneway") or _route_direction(chain, i) != -1:
                continue
            neighbours = (i - 1, i + 1)
            if all(
                chain[j] is not None and _direction_is_fixed(chain[j]) and _route_direction(chain, j) == 1
                for j in neighbours
            ):
                found.add(way.id)
    return found


_NAME_KEYS = ("name:en", "name:de", "name:it", "name:lld")


def _place(el: dict[str, Any], tags: dict[str, str]) -> Place | None:
    """A village, pass or hut from a node or a (building) way; None for anything else."""
    name = tags.get("name")
    if not name or _is_inactive(tags):
        return None
    if tags.get("place") in ("town", "village", "hamlet") and el.get("type") == "node":
        kind, tag = "village", tags["place"]
    elif tags.get("mountain_pass") == "yes" and el.get("type") == "node":
        kind, tag = "pass", "pass"
    elif tags.get("tourism") == "alpine_hut":
        kind, tag = "hut", "alpine_hut"
    elif tags.get("amenity") in ("restaurant", "bar", "cafe"):
        kind, tag = "hut", tags["amenity"]
    else:
        return None
    if el.get("type") == "node":
        lon, lat = el.get("lon"), el.get("lat")
    elif el.get("geometry"):
        geom = el["geometry"]
        lon = sum(g["lon"] for g in geom) / len(geom)
        lat = sum(g["lat"] for g in geom) / len(geom)
    elif el.get("bounds"):
        b = el["bounds"]
        lon, lat = (b["minlon"] + b["maxlon"]) / 2, (b["minlat"] + b["maxlat"]) / 2
    else:
        return None
    if lon is None or lat is None:
        return None
    aliases = sorted({tags[k] for k in _NAME_KEYS if tags.get(k) and tags[k] != name})
    return Place(
        f"{el['type'][0]}{el['id']}", name, kind, round(lon, 6), round(lat, 6), aliases,
        tag=tag,
    )


# ---------------------------------------------------------------------------
# Tag interpretation helpers

def run_name(tags: dict[str, str]) -> str | None:
    return tags.get("piste:name") or tags.get("name") or None


def run_ref(tags: dict[str, str]) -> str | None:
    return tags.get("piste:ref") or tags.get("ref") or None


def run_difficulty(tags: dict[str, str]) -> str | None:
    d = tags.get("piste:difficulty")
    if d in DIFFICULTIES:
        return d
    if tags.get("piste:grooming") == "backcountry":
        return "freeride"
    return None


# Gondolas and cable cars normally carry people down as well (e.g. Borest between Colfosco and
# Corvara on the Sella Ronda). Chairlifts and drag lifts only when tagged oneway=no.
_TWO_WAY_LIFTS = {"gondola", "cable_car"}


def lift_two_way(tags: dict[str, str]) -> bool:
    if tags.get("oneway") == "no":
        return True
    return tags.get("aerialway") in _TWO_WAY_LIFTS and tags.get("oneway") != "yes"


def is_bidirectional(tags: dict[str, str]) -> bool:
    return tags.get("oneway") == "no" or tags.get("piste:oneway") == "no"


_DURATION_RE = re.compile(r"^\s*(?:(\d+):)?(\d+(?:\.\d+)?)\s*(min|mins|minutes|m)?\s*$")


def lift_duration_s(tags: dict[str, str]) -> float | None:
    """Parse aerialway:duration (minutes, 'mm', 'hh:mm' or 'mm:ss' style) into seconds."""
    raw = tags.get("aerialway:duration")
    if not raw:
        return None
    m = _DURATION_RE.match(raw)
    if not m:
        return None
    first, second = m.group(1), float(m.group(2))
    if first is None:
        minutes = second  # plain minutes, e.g. "7"
    elif int(first) == 0:
        minutes = second  # "hh:mm" with zero hours, e.g. "00:07"
    else:
        minutes = int(first) + second / 60.0  # "07:30" as hh:mm (7.5 h) is implausible: read as mm:ss
    if minutes <= 0 or minutes > 60:
        return None
    return round(minutes * 60.0, 1)
