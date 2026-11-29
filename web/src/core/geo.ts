import type { LonLat } from './types';

export const EARTH_RADIUS_M = 6_371_008.8;
const RAD = Math.PI / 180;

export function distance(a: LonLat, b: LonLat): number {
  const lat1 = a[1] * RAD;
  const lat2 = b[1] * RAD;
  const dLat = lat2 - lat1;
  const dLon = (b[0] - a[0]) * RAD;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) ** 2;
  return 2 * EARTH_RADIUS_M * Math.asin(Math.min(1, Math.sqrt(h)));
}

export function lineLength(line: LonLat[]): number {
  let total = 0;
  for (let i = 0; i + 1 < line.length; i++) total += distance(line[i]!, line[i + 1]!);
  return total;
}

export interface Projection {
  distance: number;
  along: number;
  fraction: number;
}

/** Closest point on a polyline (local equirectangular approximation, like SkiCore's Geo.project). */
export function project(p: LonLat, line: LonLat[]): Projection | null {
  if (line.length === 0) return null;
  if (line.length === 1) return { distance: distance(p, line[0]!), along: 0, fraction: 0 };
  const mLat = EARTH_RADIUS_M * RAD;
  const mLon = mLat * Math.cos(p[1] * RAD);
  let bestD2 = Infinity;
  let bestAlong = 0;
  let cumulative = 0;
  for (let i = 0; i + 1 < line.length; i++) {
    const a = line[i]!;
    const b = line[i + 1]!;
    const ax = (a[0] - p[0]) * mLon;
    const ay = (a[1] - p[1]) * mLat;
    const dx = (b[0] - a[0]) * mLon;
    const dy = (b[1] - a[1]) * mLat;
    const len2 = dx * dx + dy * dy;
    const t = len2 > 0 ? Math.min(1, Math.max(0, -(ax * dx + ay * dy) / len2)) : 0;
    const cx = ax + t * dx;
    const cy = ay + t * dy;
    const d2 = cx * cx + cy * cy;
    const seg = distance(a, b);
    if (d2 < bestD2) {
      bestD2 = d2;
      bestAlong = cumulative + t * seg;
    }
    cumulative += seg;
  }
  return { distance: Math.sqrt(bestD2), along: bestAlong, fraction: cumulative > 0 ? bestAlong / cumulative : 0 };
}

export type BBox = [number, number, number, number]; // west, south, east, north

export function bboxOf(points: Iterable<LonLat>): BBox | null {
  let w = Infinity, s = Infinity, e = -Infinity, n = -Infinity;
  for (const [lon, lat] of points) {
    w = Math.min(w, lon);
    e = Math.max(e, lon);
    s = Math.min(s, lat);
    n = Math.max(n, lat);
  }
  return Number.isFinite(w) ? [w, s, e, n] : null;
}
