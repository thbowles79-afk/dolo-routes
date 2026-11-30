import type { DifficultyLimit, RoutePreferences, SkiAbility, Waypoint } from './types';
import { DEFAULT_PREFERENCES } from './types';

/**
 * Route links: a route (stops + preferences) packed into a URL so it can travel between the
 * web planner and the iPhone app. Format v1 = base64url (no padding) of canonical JSON with
 * sorted keys: {"d"?: dataVersion, "n"?: name, "p": preferences, "v": 1, "w": waypoints}.
 * Same encoding in Swift (SkiCore/RouteLink.swift) and Python (tools/skidata/fixtures.py).
 */
export interface RouteLink {
  v: 1;
  n?: string;
  w: Waypoint[];
  p: RoutePreferences;
  d?: string;
}

export const APP_SCHEME_URL = 'doloroutes://route';

const LIMITS: DifficultyLimit[] = ['easy', 'intermediate', 'advanced', 'expert'];
const ABILITIES: SkiAbility[] = ['relaxed', 'average', 'sporty'];

export function canonicalJSON(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonicalJSON).join(',')}]`;
  if (value && typeof value === 'object') {
    const entries = Object.entries(value as Record<string, unknown>)
      .filter(([, v]) => v !== undefined)
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
    return `{${entries.map(([k, v]) => `${JSON.stringify(k)}:${canonicalJSON(v)}`).join(',')}}`;
  }
  return JSON.stringify(value);
}

function toBase64Url(bytes: Uint8Array): string {
  let bin = '';
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function fromBase64Url(s: string): Uint8Array {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/');
  const bin = atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4));
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

export function encodeRouteLink(link: RouteLink): string {
  const payload: RouteLink = {
    v: 1,
    w: link.w,
    p: { ...link.p, avoidedEdgeIDs: [...link.p.avoidedEdgeIDs].sort() },
  };
  // Only written when on, so links without ski buses read exactly as before buses existed.
  if (!payload.p.useSkiBuses) delete payload.p.useSkiBuses;
  if (link.n) payload.n = link.n;
  if (link.d) payload.d = link.d;
  return toBase64Url(new TextEncoder().encode(canonicalJSON(payload)));
}

/** Decodes and validates; throws on anything malformed. */
export function decodeRouteLink(encoded: string): RouteLink {
  const raw = JSON.parse(new TextDecoder().decode(fromBase64Url(encoded.trim()))) as Record<string, unknown>;
  if (raw.v !== 1) throw new Error('Unsupported route link version');
  if (!Array.isArray(raw.w)) throw new Error('Route link has no stops');
  const w: Waypoint[] = raw.w.map((x: unknown) => {
    const o = x as Record<string, unknown>;
    if (typeof o.edge === 'string') return { edge: o.edge };
    if (typeof o.node === 'number' && Number.isFinite(o.node)) return { node: o.node };
    throw new Error('Invalid stop in route link');
  });
  const p = (raw.p ?? {}) as Record<string, unknown>;
  const prefs: RoutePreferences = {
    maxDifficulty: LIMITS.includes(p.maxDifficulty as DifficultyLimit)
      ? (p.maxDifficulty as DifficultyLimit)
      : DEFAULT_PREFERENCES.maxDifficulty,
    ability: ABILITIES.includes(p.ability as SkiAbility) ? (p.ability as SkiAbility) : DEFAULT_PREFERENCES.ability,
    avoidDragLifts: p.avoidDragLifts === true,
    allowFreeride: p.allowFreeride === true,
    avoidedEdgeIDs: Array.isArray(p.avoidedEdgeIDs) ? p.avoidedEdgeIDs.filter((x): x is string => typeof x === 'string') : [],
  };
  if (p.useSkiBuses === true) prefs.useSkiBuses = true;
  const link: RouteLink = { v: 1, w, p: prefs };
  if (typeof raw.n === 'string' && raw.n) link.n = raw.n.slice(0, 120);
  if (typeof raw.d === 'string' && raw.d) link.d = raw.d;
  return link;
}

/** Reads `#r=<link>` from a location hash. */
export function linkFromHash(hash: string): RouteLink | null {
  const m = /[#&]r=([A-Za-z0-9_-]+)/.exec(hash);
  if (!m?.[1]) return null;
  try {
    return decodeRouteLink(m[1]);
  } catch {
    return null;
  }
}

export function appURL(encoded: string): string {
  return `${APP_SCHEME_URL}?r=${encoded}`;
}
