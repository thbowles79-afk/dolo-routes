"""Small, dependency-free geodesy helpers (WGS84 lon/lat in degrees)."""

from __future__ import annotations

import math
from typing import Iterable, Sequence

EARTH_RADIUS_M = 6_371_008.8

LonLat = tuple[float, float]
BBox = tuple[float, float, float, float]  # (west, south, east, north)


def haversine_m(a: LonLat, b: LonLat) -> float:
    lon1, lat1 = map(math.radians, a)
    lon2, lat2 = map(math.radians, b)
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    h = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * EARTH_RADIUS_M * math.asin(min(1.0, math.sqrt(h)))


def polyline_length_m(coords: Sequence[LonLat]) -> float:
    return sum(haversine_m(coords[i], coords[i + 1]) for i in range(len(coords) - 1))


def bbox_of(coords: Iterable[LonLat]) -> BBox:
    lons, lats = zip(*coords)
    return (min(lons), min(lats), max(lons), max(lats))


def union_bbox(a: BBox, b: BBox) -> BBox:
    return (min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))


def pad_bbox(b: BBox, meters: float) -> BBox:
    mid_lat = math.radians((b[1] + b[3]) / 2)
    dlat = meters / 111_195.0
    dlon = meters / (111_195.0 * max(0.01, math.cos(mid_lat)))
    return (b[0] - dlon, b[1] - dlat, b[2] + dlon, b[3] + dlat)


def bboxes_intersect(a: BBox, b: BBox) -> bool:
    return not (a[2] < b[0] or b[2] < a[0] or a[3] < b[1] or b[3] < a[1])


def bbox_area_deg2(b: BBox) -> float:
    return max(0.0, b[2] - b[0]) * max(0.0, b[3] - b[1])


def tile_xy(lon: float, lat: float, zoom: int) -> tuple[int, int]:
    n = 2 ** zoom
    lat = max(-85.05112878, min(85.05112878, lat))
    x = int((lon + 180.0) / 360.0 * n)
    lat_rad = math.radians(lat)
    y = int((1.0 - math.asinh(math.tan(lat_rad)) / math.pi) / 2.0 * n)
    return min(n - 1, max(0, x)), min(n - 1, max(0, y))


def tile_count(b: BBox, min_zoom: int, max_zoom: int) -> int:
    """Number of XYZ tiles covering bbox for every zoom in [min_zoom, max_zoom]."""
    total = 0
    for z in range(min_zoom, max_zoom + 1):
        x0, y0 = tile_xy(b[0], b[3], z)  # north-west
        x1, y1 = tile_xy(b[2], b[1], z)  # south-east
        total += (x1 - x0 + 1) * (y1 - y0 + 1)
    return total


def point_in_ring(pt: LonLat, ring: Sequence[LonLat]) -> bool:
    """Ray casting; ring may or may not repeat its first point."""
    x, y = pt
    inside = False
    n = len(ring)
    j = n - 1
    for i in range(n):
        xi, yi = ring[i]
        xj, yj = ring[j]
        if (yi > y) != (yj > y):
            x_cross = (xj - xi) * (y - yi) / (yj - yi) + xi
            if x < x_cross:
                inside = not inside
        j = i
    return inside


class GridIndex:
    """Uniform grid over lon/lat for radius queries of points (~cell_m wide cells)."""

    def __init__(self, cell_m: float = 100.0, ref_lat: float = 46.5):
        self.cell_m = cell_m
        self.cell_lat = cell_m / 111_195.0
        self.cell_lon = cell_m / (111_195.0 * math.cos(math.radians(ref_lat)))
        self.cells: dict[tuple[int, int], list[tuple[LonLat, object]]] = {}

    def _key(self, p: LonLat) -> tuple[int, int]:
        return (int(math.floor(p[0] / self.cell_lon)), int(math.floor(p[1] / self.cell_lat)))

    def insert(self, p: LonLat, payload: object) -> None:
        self.cells.setdefault(self._key(p), []).append((p, payload))

    def query(self, p: LonLat, radius_m: float) -> list[tuple[float, object]]:
        kx, ky = self._key(p)
        r = int(math.ceil(radius_m / self.cell_m)) + 1
        out: list[tuple[float, object]] = []
        for dx in range(-r, r + 1):
            for dy in range(-r, r + 1):
                for q, payload in self.cells.get((kx + dx, ky + dy), ()):
                    d = haversine_m(p, q)
                    if d <= radius_m:
                        out.append((d, payload))
        out.sort(key=lambda t: t[0])
        return out
