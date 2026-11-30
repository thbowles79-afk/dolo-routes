"""Ready-made tours (data/tours.json): classic ski circuits as editable routes, and the routes the classic-route
checks plan on every new dataset.

Stops name lifts by their OSM way id, so they survive data refreshes: {"lift": id} rides the lift,
{"liftBottom": id} ends (or starts) at its valley station.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from .graph import Network

DEFAULT_PATH = Path(__file__).resolve().parents[1] / "data" / "tours.json"


class TourError(ValueError):
    pass


def load(path: Path = DEFAULT_PATH) -> list[dict[str, Any]]:
    return json.loads(path.read_text(encoding="utf-8"))["tours"]


def resolve(net: Network, tours: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Tours as the apps load them: waypoints in route-link form ({"edge"} / {"node"}) and preference overrides.

    Raises TourError when a lift a tour needs is no longer in the network.
    """
    lifts = {e.osm_id: e for e in net.edges if e.kind == "lift" and not e.descent and e.osm_id is not None}
    out = []
    for tour in tours:
        waypoints: list[dict[str, Any]] = []
        for stop in tour["stops"]:
            osm_id = stop.get("lift", stop.get("liftBottom"))
            edge = lifts.get(osm_id)
            if edge is None:
                raise TourError(f"tour {tour['id']!r}: lift {osm_id} is not in the ski data")
            waypoints.append({"edge": edge.id} if "lift" in stop else {"node": edge.frm})
        out.append({
            "id": tour["id"],
            "name": tour["name"],
            "description": tour["description"],
            "waypoints": waypoints,
            "prefs": tour.get("prefs", {}),
        })
    return out
