"""Serialize the network into the app's bundled dataset format (schema 2: adds "bus" edges).

The Swift decoder lives in Packages/SkiCore/Sources/SkiCore/SkiDataset.swift. Keep them in sync.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path

from .geo import BBox
from .graph import Network
from .regions import Region

SCHEMA_VERSION = 2
ATTRIBUTION = "Piste and lift data © OpenStreetMap contributors, available under the ODbL 1.0"


def _r(v: float) -> float:
    return round(v, 5)  # ~1 m precision is plenty for pistes


def to_dataset(
    net: Network, regions: list[Region], bbox: BBox, stats: dict, generated_at: datetime | None = None,
    tours: list[dict] | None = None, places: list[dict] | None = None,
) -> dict:
    ts = (generated_at or datetime.now(timezone.utc)).replace(microsecond=0)
    edges = []
    for e in net.edges:
        d: dict = {
            "id": e.id,
            "kind": e.kind,
            "from": e.frm,
            "to": e.to,
            "lengthM": e.length_m,
            "geometry": [[_r(lon), _r(lat)] for lon, lat in e.coords],
        }
        for key, val in (
            ("name", e.name),
            ("ref", e.ref),
            ("difficulty", e.difficulty),
            ("liftType", e.lift_type),
            ("durationS", e.duration_s),
            ("osmId", e.osm_id),
            ("area", e.area),
            ("descent", True if e.descent else None),
            ("intervalS", e.interval_s),
            ("note", e.note),
            ("fromStop", e.from_stop),
            ("toStop", e.to_stop),
        ):
            if val is not None:
                d[key] = val
        edges.append(d)
    dataset = {
        "schema": SCHEMA_VERSION,
        "dataVersion": ts.strftime("%Y%m%dT%H%M%SZ"),
        "generatedAt": ts.isoformat().replace("+00:00", "Z"),
        "attribution": ATTRIBUTION,
        "bbox": [_r(v) for v in bbox],
        "nodes": [{"id": nid, "lon": _r(c[0]), "lat": _r(c[1])} for nid, c in sorted(net.nodes.items())],
        "edges": edges,
        "regions": [r.to_json() for r in regions],
        "stats": stats,
    }
    if tours:
        dataset["tours"] = tours  # ready-made tours (tours.py); apps that don't know them ignore the key
    if places:
        dataset["places"] = places  # villages, passes and huts to search for (places.py); optional like tours
    return dataset


def write_json(obj: dict, path: Path, pretty: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(obj, ensure_ascii=False, indent=1 if pretty else None, separators=None if pretty else (",", ":"))
    path.write_text(text + "\n", encoding="utf-8")
