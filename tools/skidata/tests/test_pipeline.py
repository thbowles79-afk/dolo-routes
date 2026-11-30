import json
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import fixtures  # noqa: E402
from build_dataset import DOLOMITES_BBOX, main as build_main  # noqa: E402
from skidata import buses, osm, places, tours  # noqa: E402
from skidata.geo import haversine_m, tile_count  # noqa: E402
from skidata.graph import Edge, Network, build_network, quality_report  # noqa: E402
from skidata.regions import MAX_TILES, build_regions  # noqa: E402
from skidata.routing import Preferences, edge_cost_s, plan, route_seconds  # noqa: E402


@pytest.fixture(scope="module")
def data():
    return osm.parse_overpass(fixtures.overpass_fixture())


@pytest.fixture(scope="module")
def net(data):
    return build_network(data)


def ids(net):
    return {e.id: e for e in net.edges}


# --- parsing -----------------------------------------------------------------

def test_parse_keeps_only_skiable_features(data):
    assert sorted(w.id for w in data.lifts) == [100, 104, 107]  # goods lift dropped
    assert sorted(w.id for w in data.runs) == [101, 102, 103, 105, 106, 108]  # piste polygon dropped
    assert [a.name for a in data.areas] == ["Testberg"]


def test_relation_tags_are_inherited(data):
    black = next(w for w in data.runs if w.id == 102)
    assert osm.run_name(black.tags) == "Black Wall"
    assert osm.run_ref(black.tags) == "2"


@pytest.mark.parametrize(
    "raw,expected",
    [("6", 360.0), ("6.5", 390.0), ("00:07", 420.0), ("07:30", 450.0), ("8 min", 480.0), ("abc", None), ("0", None), ("90", None)],
)
def test_lift_duration_parsing(raw, expected):
    assert osm.lift_duration_s({"aerialway:duration": raw}) == expected


def test_inactive_features_are_skipped():
    raw = {"elements": [
        fixtures.way(1, [1, 2], {"aerialway": "chair_lift", "disused": "yes"}),
        fixtures.way(2, [10, 11], {"piste:type": "downhill", "piste:status": "abandoned"}),
    ]}
    parsed = osm.parse_overpass(raw)
    assert parsed.lifts == [] and parsed.runs == []


# --- graph -------------------------------------------------------------------

def test_lifts_are_directed_bottom_to_top(net):
    gondola = ids(net)["l100"]
    assert (gondola.frm, gondola.to, gondola.kind, gondola.lift_type) == (1, 2, "lift", "gondola")
    assert gondola.duration_s == 360.0
    assert gondola.area == "Testberg"


def test_snapping_links_runs_and_lifts(net):
    links = {(e.frm, e.to) for e in net.edges if e.kind == "link"}
    assert (2, 10) in links  # gondola top -> start of the two runs
    assert (2, 40) in links  # gondola top -> Panorama
    assert (12, 1) in links  # run end -> gondola bottom
    assert (42, 30) in links  # Panorama end -> Upper Chair bottom
    assert (12, 70) in links  # run end -> kids t-bar
    for e in net.edges:
        if e.kind == "link":
            assert e.length_m <= 60.0 + 1e-6


def test_runs_are_split_at_junctions():
    nodes = {1: (11.0, 46.0), 2: (11.0, 45.99), 3: (11.0, 45.98), 4: (10.99, 45.995)}
    def w(wid, ns, tags):
        return {"type": "way", "id": wid, "nodes": ns, "geometry": [{"lon": nodes[n][0], "lat": nodes[n][1]} for n in ns], "tags": tags}
    raw = {"elements": [
        w(1, [1, 2, 3], {"piste:type": "downhill", "piste:difficulty": "easy"}),
        w(2, [4, 2], {"piste:type": "downhill", "piste:difficulty": "intermediate", "oneway": "no"}),
    ]}
    net = build_network(osm.parse_overpass(raw))
    got = sorted(e.id for e in net.edges)
    assert got == ["r1:1-2", "r1:2-3", "r2:2-4", "r2:4-2"]


def test_every_lift_is_part_of_a_loop(net):
    report = quality_report(net)
    assert report["lifts"] == 3
    assert report["liftsInLoopsShare"] == 1.0


# --- routing -----------------------------------------------------------------

def test_difficulty_filter_changes_route(net):
    black = plan(net, [{"edge": "l100"}, {"node": 1}], Preferences(max_difficulty="advanced"))
    blue = plan(net, [{"edge": "l100"}, {"node": 1}], Preferences(max_difficulty="easy"))
    assert [net.edges[i].id for i in black] == ["l100", "x2-10", "r102:10-12", "x12-1"]
    assert [net.edges[i].id for i in blue] == ["l100", "x2-10", "r101:10-12", "x12-1"]


def test_unknown_difficulty_counts_as_red():
    from skidata.graph import Edge
    unknown = Edge("r", "run", 1, 2, [(0, 0), (0, 0.001)], 100.0)
    assert edge_cost_s(unknown, Preferences(max_difficulty="easy")) is None
    assert edge_cost_s(unknown, Preferences(max_difficulty="intermediate")) == pytest.approx(100 / 6.0)


def test_avoid_drag_lifts(net):
    assert plan(net, [{"node": 1}, {"node": 71}], Preferences(max_difficulty="easy", avoid_drag_lifts=True)) is None
    assert plan(net, [{"node": 1}, {"node": 71}], Preferences(max_difficulty="easy")) is not None


def test_avoided_edge_forces_alternative(net):
    p = Preferences(max_difficulty="advanced", avoided_edge_ids={"r102:10-12"})
    route = plan(net, [{"edge": "l100"}, {"node": 1}], p)
    assert "r101:10-12" in [net.edges[i].id for i in route]


def test_explicit_edge_waypoint_overrides_difficulty(net):
    route = plan(net, [{"edge": "l100"}, {"edge": "r102:10-12"}], Preferences(max_difficulty="easy"))
    assert [net.edges[i].id for i in route] == ["l100", "x2-10", "r102:10-12"]


# --- regions / export -----------------------------------------------------------

def test_tile_count_basics():
    assert tile_count((-180, -85, 180, 85), 0, 0) == 1
    assert tile_count((-180, -85, 180, 85), 1, 1) == 4


def test_whole_dolomites_is_too_big_for_one_download():
    # Justifies per-area regions: OpenFreeMap allows <= 3000 tiles per user-initiated download.
    assert tile_count(DOLOMITES_BBOX, 8, 14) > 3000


def test_regions_respect_tile_budget(net):
    regions = build_regions(net, min_lifts=1)
    assert [r.name for r in regions] == ["Testberg"]
    assert all(r.tile_count <= MAX_TILES for r in regions)


def test_large_area_is_split_into_parts():
    from skidata.graph import Edge, Network
    n = Network()
    a, b = (11.4, 46.2), (12.5, 46.88)
    n.nodes = {1: a, 2: b}
    n.edges = [Edge("l1", "lift", 1, 2, [a, b], haversine_m(a, b), name="Huge", lift_type="gondola"),
               Edge("l2", "lift", 2, 1, [b, a], haversine_m(a, b), name="Huge2", lift_type="gondola")]
    regions = build_regions(n)
    assert len(regions) > 1
    assert all(r.tile_count <= MAX_TILES for r in regions)
    assert len({r.id for r in regions}) == len(regions)


def test_build_cli_with_cached_input(tmp_path):
    raw = tmp_path / "raw.json"
    raw.write_text(json.dumps(fixtures.overpass_fixture()))
    out = tmp_path / "out.json"
    assert build_main(["--input", str(raw), "--out", str(out), "--min-lifts", "1"]) == 0
    ds = json.loads(out.read_text())
    assert ds["schema"] == 2
    assert {"nodes", "edges", "regions", "attribution", "dataVersion"} <= ds.keys()
    link = next(e for e in ds["edges"] if e["kind"] == "link")
    assert "name" not in link and "difficulty" not in link  # nulls omitted
    assert build_main(["--input", str(raw), "--out", str(out)]) == 2  # sanity gate: too few lifts


def test_swift_fixtures_are_up_to_date():
    """Run `make fixtures` if this fails: the Swift tests consume these files."""
    _, dataset, golden = fixtures.build()
    on_disk = json.loads((fixtures.SWIFT_FIXTURES / "testberg.json").read_text())
    golden_disk = json.loads((fixtures.SWIFT_FIXTURES / "golden_routes.json").read_text())
    assert on_disk == json.loads(json.dumps(dataset))
    assert golden_disk == json.loads(json.dumps({"cases": golden}))
    link_disk = json.loads((fixtures.SWIFT_FIXTURES / "route_link.json").read_text())
    assert link_disk == json.loads(json.dumps(fixtures.route_link_fixture()))


def test_route_link_encoding_is_canonical():
    import base64
    enc = fixtures.encode_route_link(fixtures.ROUTE_LINK_PAYLOAD)
    assert "=" not in enc and "+" not in enc and "/" not in enc
    text = base64.urlsafe_b64decode(enc + "=" * (-len(enc) % 4)).decode("utf-8")
    assert text.startswith('{"d":"20260101T000000Z","n":"Testberg loop – über')
    assert '"avoidedEdgeIDs":["l107","r102:10-12"]' in text


# --- connection pistes & gap repair --------------------------------------------

def _raw(nodes, ways):
    def w(wid, ns, tags):
        return {"type": "way", "id": wid, "nodes": ns,
                "geometry": [{"lon": nodes[n][0], "lat": nodes[n][1]} for n in ns], "tags": tags}
    return {"elements": [w(*x) for x in ways]}


def test_connection_pistes_become_two_way_links():
    # Run A ends at node 3; a mapped connection 3 -> 4 leads to lift bottom 5 (snapped, 20 m).
    nodes = {1: (11.0, 46.01), 2: (11.0, 46.005), 3: (11.0, 46.0), 4: (11.003, 46.0), 5: (11.00326, 46.0),
             6: (11.00326, 46.01)}
    raw = _raw(nodes, [
        (1, [1, 2, 3], {"piste:type": "downhill", "piste:difficulty": "easy"}),
        (2, [3, 4], {"piste:type": "connection"}),
        (3, [5, 6], {"aerialway": "chair_lift", "name": "Up"}),
    ])
    net = build_network(osm.parse_overpass(raw))
    ids = {e.id for e in net.edges}
    assert {"c2:3-4", "c2:4-3"} <= ids
    assert plan(net, [{"node": 1}, {"edge": "l3"}], Preferences()) is not None


def test_gap_repair_links_dead_end_to_nearby_lift():
    # The run ends 120 m from the lift bottom: too far for normal snapping, close enough to walk.
    nodes = {1: (11.0, 46.01), 2: (11.0, 46.0), 3: (11.00156, 46.0), 4: (11.00156, 46.01)}
    raw = _raw(nodes, [
        (1, [1, 2], {"piste:type": "downhill", "piste:difficulty": "easy"}),
        (2, [3, 4], {"aerialway": "chair_lift", "name": "Up"}),
    ])
    net = build_network(osm.parse_overpass(raw))
    assert net.repairs >= 1
    assert ("x2-3" in {e.id for e in net.edges})
    route = plan(net, [{"node": 1}, {"edge": "l2"}], Preferences())
    assert route is not None and [net.edges[i].id for i in route] == ["r1:1-2", "x2-3", "l2"]


def test_gap_repair_never_bridges_far_gaps():
    nodes = {1: (11.0, 46.01), 2: (11.0, 46.0), 3: (11.01, 46.0), 4: (11.01, 46.01)}  # ~770 m apart
    raw = _raw(nodes, [
        (1, [1, 2], {"piste:type": "downhill", "piste:difficulty": "easy"}),
        (2, [3, 4], {"aerialway": "chair_lift"}),
    ])
    net = build_network(osm.parse_overpass(raw))
    assert net.repairs == 0


def test_gondolas_can_be_ridden_down_with_a_penalty(net):
    down = ids(net)["l100-down"]
    assert (down.frm, down.to, down.descent) == (2, 1, True)
    assert "l104-down" not in ids(net)  # chairlifts stay one-way
    up = edge_cost_s(ids(net)["l100"], Preferences())
    assert edge_cost_s(down, Preferences()) == pytest.approx(up + 300.0)
    # Skiing down still beats riding down when it's allowed...
    route = plan(net, [{"edge": "l100"}, {"node": 1}], Preferences(max_difficulty="advanced"))
    assert "l100-down" not in [net.edges[i].id for i in route]


# --- runs mapped against the skiing direction --------------------------------------

def _ronda(plateau_tags=None, order=(10, 11, 12, 13), exit_tags=None):
    """Lift up, a one-way run, a plateau run drawn backwards (4 -> 3), then a one-way run on.

    Like Città dei Sassi on the green Sella Ronda: the route relation skis the plateau 3 -> 4.
    """
    nodes = {1: (11.0, 46.0), 2: (11.0, 46.01), 3: (11.005, 46.01), 4: (11.01, 46.01), 5: (11.01, 46.0)}
    oneway = {"piste:type": "downhill", "piste:difficulty": "easy", "oneway": "yes"}
    raw = _raw(nodes, [
        (10, [1, 2], {"aerialway": "chair_lift", "name": "Up"}),
        (11, [2, 3], oneway),
        (12, [4, 3], {"piste:type": "downhill", "piste:difficulty": "easy", **(plateau_tags or {})}),
        (13, [4, 5], exit_tags or oneway),
    ])
    raw["elements"].append({
        "type": "relation", "id": 99, "tags": {"type": "route", "route": "piste", "piste:type": "downhill"},
        "members": [{"type": "way", "ref": ref, "role": ""} for ref in order],
    })
    return build_network(osm.parse_overpass(raw))


def test_route_relation_adds_the_skied_direction_of_a_backwards_run():
    net = _ronda()
    assert {"r12:4-3", "r12:3-4"} <= {e.id for e in net.edges}  # drawn direction kept, skied one added
    route = plan(net, [{"edge": "l10"}, {"edge": "r13:4-5"}], Preferences())
    assert [net.edges[i].id for i in route] == ["l10", "r11:2-3", "r12:3-4", "r13:4-5"]


@pytest.mark.parametrize("case", [
    {"plateau_tags": {"oneway": "yes"}},       # explicitly one-way: the tag wins
    {"order": (13, 12, 11, 10)},               # members listed end to start: not a reversal
    {"exit_tags": {"piste:type": "downhill"}},  # neighbour without a fixed direction: no evidence
])
def test_route_relation_needs_clear_evidence(case):
    assert "r12:3-4" not in {e.id for e in _ronda(**case).edges}


# --- ski buses ------------------------------------------------------------------------

def _testberg_with_buses():
    net = build_network(osm.parse_overpass(fixtures.overpass_fixture()))
    buses.add_ski_buses(net, fixtures.TESTBERG_BUSES)
    return net


def test_bus_edges_join_lift_valley_stations():
    net = _testberg_with_buses()
    up = ids(net)["bshuttle:valley-upper"]
    assert (up.kind, up.frm, up.to) == ("bus", 1, 30)  # Valley Gondola bottom -> Upper Chair bottom
    assert (up.duration_s, up.interval_s) == (360.0, 1200.0)
    assert (up.from_stop, up.to_stop, up.note) == ("Testberg valley", "Upper Chair", "Free with the ski pass")
    assert up.coords[0] == net.nodes[1] and up.coords[-1] == net.nodes[30]
    assert ids(net)["bshuttle:upper-valley"].duration_s == 300.0


def test_ski_buses_are_only_used_when_turned_on():
    up = ids(_testberg_with_buses())["bshuttle:valley-upper"]
    assert edge_cost_s(up, Preferences()) is None
    assert edge_cost_s(up, Preferences(use_ski_buses=True)) == pytest.approx(360.0 + 600.0)  # ride + half the interval
    assert Preferences.from_json({"useSkiBuses": True}).use_ski_buses
    assert not Preferences.from_json({}).use_ski_buses


def test_every_stop_pair_along_a_line_is_one_ride():
    """Riding through a stop must not add a second wait, so pairs get their own edge."""
    net = Network(nodes={1: (11.0, 46.0), 2: (11.0, 46.01), 3: (11.0, 46.02), 4: (11.0, 46.03)})
    net.edges = [Edge(f"l{i}", "lift", n, 4, [net.nodes[n], net.nodes[4]], 100.0, lift_type="chair_lift", osm_id=i)
                 for i, n in ((10, 1), (11, 2), (12, 3))]
    config = {"stops": {s: {"name": s.upper(), "liftBottom": osm_id} for s, osm_id in (("a", 10), ("b", 11), ("c", 12))},
              "lines": [{"id": "x", "name": "X", "intervalMin": 10, "via": {"a>b": [[11.001, 46.005]]},
                         "directions": [{"stops": ["a", "b", "c"], "minutes": [0, 4, 9]}]}]}
    assert buses.add_ski_buses(net, config) == 3
    ac = ids(net)["bx:a-c"]
    assert ac.duration_s == 540.0
    assert ac.coords == [(11.0, 46.0), (11.001, 46.005), (11.0, 46.01), (11.0, 46.02)]  # via point kept
    assert "bx:c-a" not in ids(net)  # one direction only


def test_missing_bus_stop_is_skipped_with_a_warning():
    net = build_network(osm.parse_overpass(fixtures.overpass_fixture()))
    config = json.loads(json.dumps(fixtures.TESTBERG_BUSES))
    config["stops"]["upper"]["liftBottom"] = 999999
    warnings: list[str] = []
    assert buses.add_ski_buses(net, config, warn=warnings.append) == 0
    assert warnings and "999999" in warnings[0]


# The real data: every curated stop must still exist, and the buses must close the gaps they're for.

def _real_network() -> Network:
    d = json.loads((fixtures.REPO / "App" / "Resources" / "SkiData" / "dolomites.json").read_text())
    net = Network(nodes={n["id"]: (n["lon"], n["lat"]) for n in d["nodes"]})
    net.edges = [Edge(e["id"], e["kind"], e["from"], e["to"], [tuple(c) for c in e["geometry"]], e["lengthM"],
                      e.get("name"), e.get("ref"), e.get("difficulty"), e.get("liftType"), e.get("durationS"),
                      e.get("osmId"), e.get("area"), e.get("descent", False), e.get("intervalS"), e.get("note"),
                      e.get("fromStop"), e.get("toStop")) for e in d["edges"]]
    return net


@pytest.fixture(scope="module")
def dolomites():
    return _real_network()


def test_curated_ski_bus_stops_exist_in_the_dolomites_dataset(dolomites):
    config = buses.load()
    lifts = {e.osm_id for e in dolomites.edges if e.kind == "lift"}
    assert {s["liftBottom"] for s in config["stops"].values()} <= lifts
    bus_ids = {e.id for e in dolomites.edges if e.kind == "bus"}
    for line in config["lines"]:
        for d in line["directions"]:
            assert f"b{line['id']}:{d['stops'][0]}-{d['stops'][-1]}" in bus_ids


@pytest.mark.parametrize("start, goal, line", [
    ("l4702282", "l30791793", "bfassa1:"),      # Canazei (Belvedere) -> Vigo (Catinaccio)
    ("l26780550", "l352383907", "bs34:"),       # Tofana -> Faloria (Cortina)
    ("l48857426", "l32126810", "barmentarola:"),  # Armentarola -> back up to Lagazuoi
])
def test_ski_buses_close_the_gaps_between_ski_areas(dolomites, start, goal, line):
    wps = [{"edge": start}, {"edge": goal}]
    assert plan(dolomites, wps, Preferences(max_difficulty="advanced")) is None
    route = plan(dolomites, wps, Preferences(max_difficulty="advanced", use_ski_buses=True))
    assert route is not None and any(dolomites.edges[i].id.startswith(line) for i in route)
    assert route_seconds(dolomites, route, Preferences()) < 3 * 3600


# --- ready-made tours & classic-route checks ------------------------------------------------

DATASET = fixtures.REPO / "App" / "Resources" / "SkiData" / "dolomites.json"


def test_tours_resolve_to_route_link_waypoints():
    net = build_network(osm.parse_overpass(fixtures.overpass_fixture()))
    (loop,) = tours.resolve(net, fixtures.TESTBERG_TOURS)
    assert loop["waypoints"] == [{"edge": "l100"}, {"edge": "l104"}, {"node": 1}]
    assert loop["prefs"] == {"maxDifficulty": "intermediate"}
    with pytest.raises(tours.TourError, match="999"):
        tours.resolve(net, [{**fixtures.TESTBERG_TOURS[0], "stops": [{"lift": 999}]}])


@pytest.fixture(scope="module")
def shipped_tours():
    return {t["id"]: t for t in json.loads(DATASET.read_text()).get("tours", [])}


@pytest.mark.parametrize("tour", tours.load(), ids=lambda t: t["id"])
def test_classic_route_still_works(dolomites, shipped_tours, tour):
    """Classic-route check. The monthly data refresh runs this suite before it publishes new data, so a change
    in OpenStreetMap that breaks a classic tour (or sends it on a detour) keeps the old data in place."""
    shipped = shipped_tours.get(tour["id"])
    assert shipped is not None, f"{tour['name']} is missing from the dataset: a lift it needs is gone"
    prefs = Preferences.from_json(shipped["prefs"])
    wps = shipped["waypoints"]
    route = plan(dolomites, wps, prefs)
    assert route is not None, f"{tour['name']} can't be planned any more"
    minutes = route_seconds(dolomites, route, prefs) / 60
    assert minutes <= tour["check"]["maxMinutes"], f"{tour['name']} now takes {minutes:.0f} min"
    for i, (a, b) in enumerate(zip(wps, wps[1:]), start=1):
        leg = plan(dolomites, [a, b], prefs)
        leg_min = route_seconds(dolomites, leg, prefs) / 60 if leg else float("inf")
        assert leg_min <= tour["check"]["maxLegMinutes"], f"{tour['name']}: stop {i} to {i + 1} takes {leg_min:.0f} min"


# --- places: villages, passes and huts ------------------------------------------------------


@pytest.fixture(scope="module")
def placed():
    data = osm.parse_overpass(fixtures.overpass_fixture())
    places.attach(data)
    net = build_network(data)
    return net, {p["name"]: p for p in places.export(net, data.places)}


def test_parse_reads_villages_passes_and_huts():
    parsed = {p.name: p for p in osm.parse_overpass(fixtures.overpass_fixture()).places}
    assert parsed["Testdorf"].kind == "village" and parsed["Testdorf"].aliases == ["Paese di Prova"]
    assert parsed["Testjoch"].kind == "pass"
    assert parsed["Baita Testa"].kind == "hut" and parsed["Baita Testa"].tag == "alpine_hut"
    assert parsed["Baita Testa"].aliases == ["Testahütte"]
    gipfel = parsed["Gipfelstube"]  # a building: its centre counts
    assert gipfel.id == "w112" and (gipfel.lon, gipfel.lat) == pytest.approx((11.82018, 46.51518), abs=1e-5)
    assert gipfel.tag == "restaurant"


def test_only_huts_on_the_pistes_are_kept(placed):
    _, by_name = placed
    assert list(by_name) == ["Testdorf", "Testjoch", "Baita Testa", "Gipfelstube"]  # kind, then name
    # Left out: the pizzeria in the village centre, the restaurant nowhere near a piste, the second Baita Testa.


def test_places_are_reached_at_a_lift_station_or_run(placed):
    net, by_name = placed
    assert by_name["Testdorf"]["node"] == 1  # the valley station
    assert by_name["Testjoch"]["node"] == 52
    assert by_name["Gipfelstube"]["node"] == 60
    assert by_name["Baita Testa"]["area"] == "Testberg"
    assert all(p["node"] in net.nodes for p in by_name.values())


def test_a_hut_half_way_down_a_run_splits_it_so_you_can_ski_to_it(placed):
    net, by_name = placed
    assert {"r103:40-41", "r103:41-42"} <= set(ids(net))
    route = plan(net, [{"edge": "l100"}, {"node": by_name["Baita Testa"]["node"]}], Preferences())
    assert [net.edges[i].id for i in route] == ["l100", "x2-40", "r103:40-41"]
    # Splitting doesn't change the time of a route that skis straight past the hut.
    plain = build_network(osm.parse_overpass(fixtures.overpass_fixture()))
    wps = [{"edge": "l100"}, {"edge": "l104"}]
    assert route_seconds(net, plan(net, wps, Preferences()), Preferences()) == pytest.approx(
        route_seconds(plain, plan(plain, wps, Preferences()), Preferences()), abs=0.01)


def test_a_village_without_a_lift_nearby_is_left_out():
    raw = fixtures.overpass_fixture()
    raw["elements"] += [
        fixtures.node(600, (11.75, 46.45), {"place": "village", "name": "Fernau"}),
        # A hamlet 1 km from the valley station is too far; one next to it counts.
        fixtures.node(601, (11.7870, 46.5000), {"place": "hamlet", "name": "Weiler"}),
        fixtures.node(602, (11.8010, 46.4995), {"place": "hamlet", "name": "Talstation"}),
    ]
    data = osm.parse_overpass(raw)
    places.attach(data)
    kept = {p.name for p in data.places}
    assert "Fernau" not in kept and "Weiler" not in kept
    assert "Talstation" in kept
