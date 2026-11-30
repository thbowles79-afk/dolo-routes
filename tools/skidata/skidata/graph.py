"""Turn OSM lifts and pistes into a directed, routable ski network.

Graph model
-----------
* Graph nodes are OSM node ids (plus their coordinates).
* ``lift`` edges run bottom -> top (OSM convention: aerialways are drawn in travel direction).
* ``run`` edges follow the piste way direction (OSM convention: downhill pistes are drawn
  downhill). Runs are split at junctions so you can join or leave them mid-way.
* ``link`` edges are short walks/skates that glue features together, because in OSM lifts
  and pistes frequently do not share nodes (e.g. a run ends 20 m before the lift bottom).
"""

from __future__ import annotations

from collections import Counter, defaultdict
from dataclasses import dataclass, field

from . import osm
from .geo import GridIndex, LonLat, bbox_area_deg2, bbox_of, haversine_m, point_in_ring, polyline_length_m


@dataclass(frozen=True)
class SnapConfig:
    lift_radius_m: float = 60.0  # run <-> lift station
    lift_to_lift_m: float = 100.0  # top of one lift -> bottom of the next
    run_radius_m: float = 35.0  # dangling run end/start -> another run
    connection_radius_m: float = 40.0  # ends of mapped connection pistes -> runs/lift stations
    # Gap repair: OSM often leaves short gaps (a run ending 120 m from the next lift in a village).
    # Only applied where the graph would otherwise be stuck, so it never shortcuts a normal route.
    repair_lift_m: float = 150.0  # dead end -> lift station
    repair_run_m: float = 100.0  # dead end -> another run
    repair_orphan_m: float = 300.0  # lift station nobody can reach <- runs (village walks, e.g. Arabba)


@dataclass
class Edge:
    id: str
    kind: str  # "lift" | "run" | "link" | "bus"
    frm: int
    to: int
    coords: list[LonLat]
    length_m: float
    name: str | None = None
    ref: str | None = None
    difficulty: str | None = None
    lift_type: str | None = None
    duration_s: float | None = None
    osm_id: int | None = None
    area: str | None = None
    descent: bool = False  # a two-way lift ridden top -> bottom
    # Ski buses only (see buses.py): how often it runs, a ticket note, and the stop names.
    interval_s: float | None = None
    note: str | None = None
    from_stop: str | None = None
    to_stop: str | None = None


@dataclass
class Network:
    nodes: dict[int, LonLat] = field(default_factory=dict)
    edges: list[Edge] = field(default_factory=list)
    repairs: int = 0  # gap-repair links added (quality metric)

    def outgoing(self) -> dict[int, list[int]]:
        out: dict[int, list[int]] = defaultdict(list)
        for i, e in enumerate(self.edges):
            out[e.frm].append(i)
        return out


def build_network(data: osm.OsmSkiData, snap: SnapConfig = SnapConfig()) -> Network:
    coord: dict[int, LonLat] = {}
    for way in data.lifts + data.runs + data.connections:
        for nid, c in zip(way.nodes, way.coords):
            coord[nid] = c

    # How many distinct run ways use each node; shared nodes are junctions.
    run_use: Counter[int] = Counter()
    for way in data.runs:
        for nid in set(way.nodes):
            run_use[nid] += 1
    conn_use: Counter[int] = Counter()
    for way in data.connections:
        for nid in set(way.nodes):
            conn_use[nid] += 1
    lift_bottoms = {w.nodes[0] for w in data.lifts}
    lift_tops = {w.nodes[-1] for w in data.lifts}
    lift_ends = lift_bottoms | lift_tops
    run_starts = {w.nodes[0] for w in data.runs}
    run_ends = {w.nodes[-1] for w in data.runs}
    endpoints = lift_ends | run_starts | run_ends

    split_nodes: set[int] = {n for n in run_use if run_use[n] >= 2 or n in endpoints or n in conn_use}
    # Places (places.attach) are reached at a run vertex: split there so it is a node you can route to.
    split_nodes |= {p.node for p in data.places if p.node is not None}
    conn_split: set[int] = {
        n for n in conn_use if conn_use[n] >= 2 or n in run_use or n in lift_ends
    } | {w.nodes[0] for w in data.connections} | {w.nodes[-1] for w in data.connections}

    # Spatial index of every run vertex: payload = (node id, run way id)
    index = GridIndex(cell_m=100.0)
    for way in data.runs:
        for nid, c in zip(way.nodes, way.coords):
            index.insert(c, (nid, way.id))
    station_index = GridIndex(cell_m=100.0)
    for n in lift_bottoms:
        station_index.insert(coord[n], n)

    links: dict[tuple[int, int], None] = {}
    repair_links: set[tuple[int, int]] = set()

    def nearest_per_way(node: int, radius: float, exclude_ways: set[int] | None = None) -> list[int]:
        best: dict[int, tuple[float, int]] = {}
        for d, (nid, wid) in index.query(coord[node], radius):
            if exclude_ways and wid in exclude_ways:
                continue
            if nid == node:
                continue
            if wid not in best or d < best[wid][0]:
                best[wid] = (d, nid)
        return [nid for _, nid in sorted(best.values())]

    def add_link(a: int, b: int, repair: bool = False) -> bool:
        if a == b or (a, b) in links:
            return False
        links[(a, b)] = None
        if repair:
            repair_links.add((a, b))
        if a in run_use:
            split_nodes.add(a)
        if b in run_use:
            split_nodes.add(b)
        return True

    for lift in data.lifts:
        bottom, top = lift.nodes[0], lift.nodes[-1]
        two_way = osm.lift_two_way(lift.tags)
        for v in nearest_per_way(bottom, snap.lift_radius_m):
            add_link(v, bottom)  # ski into the lift
            if two_way:
                add_link(bottom, v)  # ...or arrive by riding it down
        for v in nearest_per_way(top, snap.lift_radius_m):
            add_link(top, v)  # leave the lift onto a run
            if two_way:
                add_link(v, top)  # ...or board at the top to ride down
        for other in data.lifts:
            if other.id != lift.id and haversine_m(coord[top], coord[other.nodes[0]]) <= snap.lift_to_lift_m:
                add_link(top, other.nodes[0])

    linked_targets = {b for (_, b) in links}
    linked_sources = {a for (a, _) in links}
    for way in data.runs:
        end, start = way.nodes[-1], way.nodes[0]
        if run_use[end] == 1 and end not in lift_bottoms and end not in linked_sources and end not in conn_use:
            for v in nearest_per_way(end, snap.run_radius_m, exclude_ways={way.id}):
                add_link(end, v)
        if run_use[start] == 1 and start not in lift_tops and start not in linked_targets and start not in conn_use:
            for v in nearest_per_way(start, snap.run_radius_m, exclude_ways={way.id}):
                add_link(v, start)

    # Mapped connection pistes (piste:type=connection) are walk/skate links in both directions.
    # Their loose ends are glued to nearby runs and lift stations.
    for way in data.connections:
        for end in {way.nodes[0], way.nodes[-1]}:
            if end in run_use or end in lift_ends or conn_use[end] > 1:
                continue
            for v in nearest_per_way(end, snap.connection_radius_m)[:2]:
                add_link(end, v)
                add_link(v, end)
            for d, station in station_index.query(coord[end], snap.connection_radius_m)[:1]:
                add_link(end, station)
            for top in lift_tops:
                if haversine_m(coord[end], coord[top]) <= snap.connection_radius_m:
                    add_link(top, end)

    run_ways_of: dict[int, set[int]] = defaultdict(set)
    for way in data.runs:
        for nid in way.nodes:
            run_ways_of[nid].add(way.id)

    def assemble() -> Network:
        net = Network()
        seen_ids: Counter[str] = Counter()

        def unique(eid: str) -> str:
            seen_ids[eid] += 1
            return eid if seen_ids[eid] == 1 else f"{eid}~{seen_ids[eid]}"

        def add_edge(e: Edge) -> None:
            net.edges.append(e)
            net.nodes[e.frm] = coord[e.frm]
            net.nodes[e.to] = coord[e.to]

        for lift in data.lifts:
            coords = lift.coords
            add_edge(
                Edge(
                    id=unique(f"l{lift.id}"),
                    kind="lift",
                    frm=lift.nodes[0],
                    to=lift.nodes[-1],
                    coords=coords,
                    length_m=round(polyline_length_m(coords), 1),
                    name=lift.tags.get("name"),
                    ref=lift.tags.get("ref"),
                    lift_type=lift.tags["aerialway"],
                    duration_s=osm.lift_duration_s(lift.tags),
                    osm_id=lift.id,
                )
            )
            if osm.lift_two_way(lift.tags):
                add_edge(
                    Edge(
                        id=unique(f"l{lift.id}-down"),
                        kind="lift",
                        frm=lift.nodes[-1],
                        to=lift.nodes[0],
                        coords=list(reversed(coords)),
                        length_m=round(polyline_length_m(coords), 1),
                        name=lift.tags.get("name"),
                        ref=lift.tags.get("ref"),
                        lift_type=lift.tags["aerialway"],
                        duration_s=osm.lift_duration_s(lift.tags),
                        osm_id=lift.id,
                        descent=True,
                    )
                )

        for way in data.runs:
            name, ref, diff = osm.run_name(way.tags), osm.run_ref(way.tags), osm.run_difficulty(way.tags)
            both = osm.is_bidirectional(way.tags) or way.id in data.two_way_runs
            for a, b, seg_coords in _segments(way, split_nodes):
                length = round(polyline_length_m(seg_coords), 1)
                add_edge(Edge(unique(f"r{way.id}:{a}-{b}"), "run", a, b, seg_coords, length, name, ref, diff, osm_id=way.id))
                if both:
                    add_edge(
                        Edge(unique(f"r{way.id}:{b}-{a}"), "run", b, a, list(reversed(seg_coords)), length, name, ref, diff, osm_id=way.id)
                    )

        for way in data.connections:
            for a, b, seg_coords in _segments(way, conn_split | split_nodes):
                length = round(polyline_length_m(seg_coords), 1)
                add_edge(Edge(unique(f"c{way.id}:{a}-{b}"), "link", a, b, seg_coords, length, osm_id=way.id))
                add_edge(Edge(unique(f"c{way.id}:{b}-{a}"), "link", b, a, list(reversed(seg_coords)), length, osm_id=way.id))

        for a, b in links:
            seg = [coord[a], coord[b]]
            add_edge(Edge(unique(f"x{a}-{b}"), "link", a, b, seg, round(haversine_m(*seg), 1)))
        net.repairs = len(repair_links)
        return net

    net = assemble()

    # Gap repair: give dead ends a way out and orphan lift stations a way in.
    for _ in range(2):
        out_deg: Counter[int] = Counter(e.frm for e in net.edges)
        changed = False
        for n in list(net.nodes):
            if out_deg[n]:
                continue
            stations = [s for _, s in station_index.query(coord[n], snap.repair_lift_m) if s != n]
            if stations:
                changed |= add_link(n, stations[0], repair=True)
                continue
            for v in nearest_per_way(n, snap.repair_run_m, exclude_ways=run_ways_of.get(n))[:2]:
                changed |= add_link(n, v, repair=True)
        # Arriving by riding the same lift down doesn't count as a way in.
        reachable_in: Counter[int] = Counter(e.to for e in net.edges if not e.descent)
        for bottom in lift_bottoms:
            if reachable_in[bottom]:
                continue
            for v in nearest_per_way(bottom, snap.repair_orphan_m)[:3]:
                changed |= add_link(v, bottom, repair=True)
        if not changed:
            break
        net = assemble()

    _assign_areas(net, data.areas)
    return net


def _segments(way: osm.Way, split_at: set[int]):
    """Split a way at the given nodes; yields (first node, last node, coords) per piece."""
    start = 0
    for i in range(1, len(way.nodes)):
        if i == len(way.nodes) - 1 or way.nodes[i] in split_at:
            seg_nodes = way.nodes[start : i + 1]
            seg_coords = way.coords[start : i + 1]
            start = i
            if len(seg_nodes) < 2 or seg_nodes[0] == seg_nodes[-1]:
                continue
            yield seg_nodes[0], seg_nodes[-1], seg_coords


def _assign_areas(net: Network, areas: list[osm.Area]) -> None:
    """Label every lift/run with the smallest named winter_sports area containing its midpoint."""
    if not areas:
        return
    boxes = [(a, bbox_of([p for r in a.rings for p in r])) for a in areas]
    boxes.sort(key=lambda t: bbox_area_deg2(t[1]))
    for e in net.edges:
        if e.kind == "link":
            continue
        mid = e.coords[len(e.coords) // 2]
        for area, b in boxes:
            if b[0] <= mid[0] <= b[2] and b[1] <= mid[1] <= b[3] and any(point_in_ring(mid, r) for r in area.rings):
                e.area = area.name
                break


# ---------------------------------------------------------------------------
# Quality metrics

def strongly_connected_components(net: Network) -> list[set[int]]:
    """Iterative Tarjan over graph nodes."""
    out = net.outgoing()
    index_of: dict[int, int] = {}
    low: dict[int, int] = {}
    on_stack: set[int] = set()
    stack: list[int] = []
    comps: list[set[int]] = []
    counter = 0
    for root in net.nodes:
        if root in index_of:
            continue
        work = [(root, 0)]
        while work:
            v, pi = work.pop()
            if pi == 0:
                index_of[v] = low[v] = counter
                counter += 1
                stack.append(v)
                on_stack.add(v)
            succ = out.get(v, [])
            recurse = False
            while pi < len(succ):
                w = net.edges[succ[pi]].to
                pi += 1
                if w not in index_of:
                    work.append((v, pi))
                    work.append((w, 0))
                    recurse = True
                    break
                if w in on_stack:
                    low[v] = min(low[v], index_of[w])
            if recurse:
                continue
            if low[v] == index_of[v]:
                comp: set[int] = set()
                while True:
                    w = stack.pop()
                    on_stack.discard(w)
                    comp.add(w)
                    if w == v:
                        break
                comps.append(comp)
            if work:
                parent = work[-1][0]
                low[parent] = min(low[parent], low[v])
    return comps


def quality_report(net: Network) -> dict[str, float | int]:
    lifts = [e for e in net.edges if e.kind == "lift" and not e.descent]  # physical lifts
    runs = [e for e in net.edges if e.kind == "run"]
    comps = strongly_connected_components(net)
    comp_of = {n: i for i, c in enumerate(comps) for n in c}
    # A lift is "usable in a loop" when its bottom and top are in the same SCC.
    loopable = sum(1 for e in lifts if comp_of.get(e.frm) == comp_of.get(e.to))
    biggest = max((len(c) for c in comps), default=0)
    return {
        "lifts": len(lifts),
        "runEdges": len(runs),
        "linkEdges": sum(1 for e in net.edges if e.kind == "link"),
        "repairLinks": net.repairs,
        "nodes": len(net.nodes),
        "runKm": round(sum(e.length_m for e in runs) / 1000.0, 1),
        "liftsInLoops": loopable,
        "liftsInLoopsShare": round(loopable / len(lifts), 3) if lifts else 0.0,
        "largestComponentNodes": biggest,
    }
