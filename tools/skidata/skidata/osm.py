"""Fetch and parse OpenStreetMap ski data (lifts, downhill pistes, ski areas) via Overpass."""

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
class OsmSkiData:
    lifts: list[Way] = field(default_factory=list)
    runs: list[Way] = field(default_factory=list)
    connections: list[Way] = field(default_factory=list)  # piste:type=connection (walk/skate links)
    areas: list[Area] = field(default_factory=list)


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
    return out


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
