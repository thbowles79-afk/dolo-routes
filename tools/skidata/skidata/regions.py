"""Offline-download regions: one per connected ski area, sized to respect tile-provider limits.

OpenFreeMap's terms allow user-initiated offline downloads of at most 3,000 tiles and 50 MB each.
Mountain vector tiles average roughly 30-40 KB, so regions are capped well below both limits.
"""

from __future__ import annotations

import re
import unicodedata
from collections import Counter, defaultdict
from dataclasses import dataclass

from .geo import BBox, bbox_of, bboxes_intersect, pad_bbox, tile_count, union_bbox
from .graph import Network

MIN_ZOOM = 8
MAX_ZOOM = 14  # OpenFreeMap vector tiles stop at z14; MapLibre over-zooms beyond
MAX_TILES = 1200
EST_TILE_BYTES = 35_000
PAD_M = 1500.0


@dataclass
class Region:
    id: str
    name: str
    bbox: BBox
    tile_count: int

    def to_json(self) -> dict:
        return {
            "id": self.id,
            "name": self.name,
            "bbox": [round(v, 5) for v in self.bbox],
            "minZoom": MIN_ZOOM,
            "maxZoom": MAX_ZOOM,
            "tileCount": self.tile_count,
            "estimatedBytes": self.tile_count * EST_TILE_BYTES,
        }


def slugify(s: str) -> str:
    s = unicodedata.normalize("NFKD", s).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", s.lower()).strip("-") or "area"


def _weak_components(net: Network) -> list[list[int]]:
    """Edge-index groups of weakly connected components."""
    parent: dict[int, int] = {}

    def find(x: int) -> int:
        parent.setdefault(x, x)
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for e in net.edges:
        ra, rb = find(e.frm), find(e.to)
        if ra != rb:
            parent[ra] = rb
    groups: dict[int, list[int]] = defaultdict(list)
    for i, e in enumerate(net.edges):
        groups[find(e.frm)].append(i)
    return list(groups.values())


def _split(b: BBox) -> list[BBox]:
    w, s, e, n = b
    if (e - w) >= (n - s):
        m = (w + e) / 2
        return [(w, s, m, n), (m, s, e, n)]
    m = (s + n) / 2
    return [(w, s, e, m), (w, m, e, n)]


def build_regions(net: Network, min_lifts: int = 2) -> list[Region]:
    clusters: list[tuple[BBox, Counter[str], list[int]]] = []
    for comp in _weak_components(net):
        lifts = [i for i in comp if net.edges[i].kind == "lift"]
        if len(lifts) < min_lifts:
            continue
        coords = [c for i in comp for c in net.edges[i].coords]
        names = Counter(net.edges[i].area for i in comp if net.edges[i].area)
        clusters.append((pad_bbox(bbox_of(coords), PAD_M), names, lifts))

    # Merge overlapping clusters while the union stays under the tile budget.
    merged = True
    while merged:
        merged = False
        for i in range(len(clusters)):
            for j in range(i + 1, len(clusters)):
                bi, ni, li = clusters[i]
                bj, nj, lj = clusters[j]
                if bboxes_intersect(bi, bj):
                    u = union_bbox(bi, bj)
                    if tile_count(u, MIN_ZOOM, MAX_ZOOM) <= MAX_TILES:
                        clusters[i] = (u, ni + nj, li + lj)
                        clusters.pop(j)
                        merged = True
                        break
            if merged:
                break

    regions: list[Region] = []
    used: Counter[str] = Counter()
    for bbox, names, lifts in sorted(clusters, key=lambda c: -len(c[2])):
        if names:
            base = names.most_common(1)[0][0]
        else:
            longest = max(lifts, key=lambda i: net.edges[i].length_m)
            base = f"Around {net.edges[longest].name or 'unnamed lift'}"
        parts = [bbox]
        while any(tile_count(p, MIN_ZOOM, MAX_ZOOM) > MAX_TILES for p in parts):
            parts = [q for p in parts for q in (_split(p) if tile_count(p, MIN_ZOOM, MAX_ZOOM) > MAX_TILES else [p])]
        for k, part in enumerate(parts):
            name = base if len(parts) == 1 else f"{base} ({k + 1}/{len(parts)})"
            slug = slugify(name)
            used[slug] += 1
            if used[slug] > 1:
                slug = f"{slug}-{used[slug]}"
            regions.append(Region(slug, name, part, tile_count(part, MIN_ZOOM, MAX_ZOOM)))
    return regions
