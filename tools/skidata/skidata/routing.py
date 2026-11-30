"""Reference router. The Swift app (SkiCore/CostModel.swift, RoutePlanner.swift) implements the
same cost model; golden fixtures generated here keep both implementations in lock-step.
If you change a constant here, change it in Swift too and regenerate fixtures (make fixtures)."""

from __future__ import annotations

import heapq
from dataclasses import dataclass, field

from .graph import Edge, Network

LIFT_SPEED_MPS = {
    "cable_car": 10.0,
    "gondola": 5.5,
    "mixed_lift": 5.0,
    "chair_lift": 4.0,
    "drag_lift": 3.0,
    "t-bar": 3.0,
    "j-bar": 3.0,
    "platter": 3.0,
    "rope_tow": 2.0,
    "magic_carpet": 0.8,
}
LIFT_WAIT_S = {
    "cable_car": 300.0,
    "gondola": 120.0,
    "mixed_lift": 120.0,
    "chair_lift": 90.0,
    "drag_lift": 60.0,
    "t-bar": 60.0,
    "j-bar": 60.0,
    "platter": 60.0,
    "rope_tow": 30.0,
    "magic_carpet": 30.0,
}
DEFAULT_LIFT_SPEED_MPS = 4.0
DEFAULT_LIFT_WAIT_S = 90.0
DRAG_LIFTS = {"drag_lift", "t-bar", "j-bar", "platter", "rope_tow"}

RUN_SPEED_MPS = {
    "novice": 6.0,
    "easy": 7.0,
    "intermediate": 6.5,
    "advanced": 5.5,
    "expert": 4.5,
    "freeride": 4.0,
}
UNKNOWN_RUN_SPEED_MPS = 6.0
ABILITY_FACTOR = {"relaxed": 0.7, "average": 1.0, "sporty": 1.3}

# Riding a gondola down is allowed but should only win when skiing isn't possible or is much slower.
DESCENT_PENALTY_S = 300.0

WALK_SPEED_MPS = 1.2
LINK_PENALTY_S = 20.0

# Unknown difficulty is treated as intermediate (red) for filtering: safer than assuming blue.
DIFFICULTY_RANK = {"novice": 0, "easy": 1, "intermediate": 2, "advanced": 3, "expert": 4}
UNKNOWN_RANK = 2


@dataclass
class Preferences:
    max_difficulty: str = "advanced"  # easy | intermediate | advanced | expert
    ability: str = "average"
    avoid_drag_lifts: bool = False
    allow_freeride: bool = False
    avoided_edge_ids: set[str] = field(default_factory=set)
    use_ski_buses: bool = False

    @staticmethod
    def from_json(d: dict) -> "Preferences":
        return Preferences(
            max_difficulty=d.get("maxDifficulty", "advanced"),
            ability=d.get("ability", "average"),
            avoid_drag_lifts=d.get("avoidDragLifts", False),
            allow_freeride=d.get("allowFreeride", False),
            avoided_edge_ids=set(d.get("avoidedEdgeIDs", [])),
            use_ski_buses=d.get("useSkiBuses", False),
        )


def lenient(ability: str) -> Preferences:
    """No restrictions: used to time explicitly chosen edges and whole routes."""
    return Preferences(max_difficulty="expert", ability=ability, allow_freeride=True, use_ski_buses=True)


def edge_cost_s(e: Edge, p: Preferences) -> float | None:
    """Expected seconds to traverse an edge, or None when the edge is not allowed."""
    if e.id in p.avoided_edge_ids:
        return None
    if e.kind == "lift":
        if p.avoid_drag_lifts and e.lift_type in DRAG_LIFTS:
            return None
        ride = e.duration_s if e.duration_s else e.length_m / LIFT_SPEED_MPS.get(e.lift_type or "", DEFAULT_LIFT_SPEED_MPS)
        penalty = DESCENT_PENALTY_S if e.descent else 0.0
        return ride + LIFT_WAIT_S.get(e.lift_type or "", DEFAULT_LIFT_WAIT_S) + penalty
    if e.kind == "run":
        if e.difficulty == "freeride":
            if not p.allow_freeride:
                return None
        elif DIFFICULTY_RANK.get(e.difficulty or "", UNKNOWN_RANK) > DIFFICULTY_RANK[p.max_difficulty]:
            return None
        speed = RUN_SPEED_MPS.get(e.difficulty or "", UNKNOWN_RUN_SPEED_MPS) * ABILITY_FACTOR[p.ability]
        return e.length_m / speed
    if e.kind == "bus":
        if not p.use_ski_buses:
            return None
        # Ride time plus the expected wait: half the time between buses.
        return (e.duration_s or 0.0) + (e.interval_s or 0.0) / 2
    return e.length_m / WALK_SPEED_MPS + LINK_PENALTY_S


def shortest_path(net: Network, out: dict[int, list[int]], src: int, dst: int, p: Preferences) -> list[int] | None:
    if src == dst:
        return []
    dist = {src: 0.0}
    prev: dict[int, int] = {}
    heap: list[tuple[float, int]] = [(0.0, src)]
    while heap:
        d, v = heapq.heappop(heap)
        if v == dst:
            break
        if d > dist.get(v, float("inf")):
            continue
        for ei in out.get(v, ()):
            e = net.edges[ei]
            c = edge_cost_s(e, p)
            if c is None:
                continue
            nd = d + c
            if nd < dist.get(e.to, float("inf")):
                dist[e.to] = nd
                prev[e.to] = ei
                heapq.heappush(heap, (nd, e.to))
    if dst not in prev:
        return None
    path: list[int] = []
    v = dst
    while v != src:
        ei = prev[v]
        path.append(ei)
        v = net.edges[ei].frm
    path.reverse()
    return path


def plan(net: Network, waypoints: list[dict], p: Preferences) -> list[int] | None:
    """waypoints: [{"node": id} | {"edge": edgeId}]; edge waypoints must be traversed."""
    if len(waypoints) < 2:
        return None
    by_id = {e.id: i for i, e in enumerate(net.edges)}
    out = net.outgoing()
    route: list[int] = []
    current: int | None = None
    for wp in waypoints:
        if "edge" in wp:
            ei = by_id.get(wp["edge"])
            if ei is None or edge_cost_s(net.edges[ei], lenient(p.ability)) is None:
                return None
            e = net.edges[ei]
            if current is not None:
                leg = shortest_path(net, out, current, e.frm, p)
                if leg is None:
                    return None
                route += leg
            route.append(ei)
            current = e.to
        else:
            node = wp["node"]
            if current is not None:
                leg = shortest_path(net, out, current, node, p)
                if leg is None:
                    return None
                route += leg
            current = node
    return route


def route_seconds(net: Network, route: list[int], p: Preferences) -> float:
    total = 0.0
    timing = lenient(p.ability)
    for ei in route:
        c = edge_cost_s(net.edges[ei], timing)
        total += c or 0.0
    return total
