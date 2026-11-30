import { distance } from './geo';
import { formatDistance } from './format';
import type { Difficulty, EdgeKind, LiftType, LonLat, OfflineRegion, Place, PlaceKind, SkiEdge, Tour } from './types';
import { DIFFICULTIES, LIFT_TYPES } from './types';

export const SUPPORTED_SCHEMA = 2;

export class SkiDataError extends Error {}

const COLOR_NAME: Record<Difficulty, string> = {
  novice: 'green',
  easy: 'blue',
  intermediate: 'red',
  advanced: 'black',
  expert: 'black',
  freeride: 'freeride',
};

const LIFT_NAME: Record<LiftType, string> = {
  cable_car: 'Cable car',
  gondola: 'Gondola',
  mixed_lift: 'Chair/gondola',
  chair_lift: 'Chairlift',
  drag_lift: 'Drag lift',
  't-bar': 'T-bar',
  'j-bar': 'J-bar',
  platter: 'Platter lift',
  rope_tow: 'Rope tow',
  magic_carpet: 'Magic carpet',
};

export const DIFFICULTY_RANK: Record<Difficulty, number> = {
  novice: 0,
  easy: 1,
  intermediate: 2,
  advanced: 3,
  expert: 4,
  freeride: 5,
};

export function colorName(d: Difficulty): string {
  return COLOR_NAME[d];
}

export function capitalize(s: string): string {
  return s.charAt(0).toUpperCase() + s.slice(1);
}

export function liftTypeName(t: LiftType | undefined): string {
  return t ? LIFT_NAME[t] : 'Lift';
}

export function isDragLift(t: LiftType | undefined): boolean {
  return t === 'drag_lift' || t === 't-bar' || t === 'j-bar' || t === 'platter' || t === 'rope_tow';
}

export function isNamed(e: SkiEdge): boolean {
  return Boolean(e.name) || Boolean(e.ref);
}

/** Human-readable name: real name, else ref, else a description. Same rules as SkiEdge.displayName in Swift. */
export function displayName(e: SkiEdge): string {
  switch (e.kind) {
    case 'lift':
      if (e.name) return e.name;
      if (e.ref) return `Lift ${e.ref}`;
      return liftTypeName(e.liftType);
    case 'run':
      if (e.name) return e.name;
      if (e.ref) return `Run ${e.ref}`;
      if (e.difficulty) return `Unnamed ${COLOR_NAME[e.difficulty]} run`;
      return 'Unmarked run';
    case 'link':
      return 'Connection';
    case 'bus':
      return e.name || 'Ski bus';
  }
}

export function maxDifficulty(ds: (Difficulty | undefined)[]): Difficulty | undefined {
  let best: Difficulty | undefined;
  for (const d of ds) if (d && (!best || DIFFICULTY_RANK[d] > DIFFICULTY_RANK[best])) best = d;
  return best;
}

/** A lift or run in search results, grouped per feature. */
export interface FeatureResult {
  key: string;
  kind: EdgeKind;
  title: string;
  subtitle: string;
  area?: string;
  difficulty?: Difficulty;
  liftType?: LiftType;
  edgeIDs: string[];
  primaryEdgeID: string;
}

/** A village, pass or hut in search results. */
export interface PlaceResult {
  key: string;
  kind: PlaceKind;
  title: string;
  subtitle: string;
  area?: string;
  place: Place;
}

export type SearchResult = FeatureResult | PlaceResult;

export function isPlaceResult(r: SearchResult): r is PlaceResult {
  return 'place' in r;
}

const PLACE_KIND_NAME: Record<PlaceKind, string> = { village: 'Village', pass: 'Mountain pass', hut: 'Hut' };

export function placeKindName(kind: PlaceKind): string {
  return PLACE_KIND_NAME[kind];
}

/** Where a place is reached, as shown under its name: "Hut · Alta Badia", "Village · lifts at Boè". */
export function placeSubtitle(net: SkiNetwork, p: Place): string {
  const parts = [placeKindName(p.kind)];
  if (p.kind === 'village') {
    const lift = net.outgoingEdges(p.node).map((i) => net.edges[i]!).find((e) => e.kind === 'lift' && !e.descent && isNamed(e));
    if (lift) parts.push(`lifts at ${displayName(lift)}`);
  } else if (p.area) {
    parts.push(p.area);
  }
  return parts.join(' · ');
}

const PLACE_KINDS: readonly string[] = ['village', 'pass', 'hut'];

/** Places with what the apps need; anything malformed is skipped (the key is optional). */
function decodePlaces(raw: unknown[]): Place[] {
  const out: Place[] = [];
  for (const item of raw) {
    const p = item as Record<string, unknown>;
    if (!p || typeof p.id !== 'string' || typeof p.name !== 'string' || !PLACE_KINDS.includes(p.kind as string)) continue;
    if (typeof p.lon !== 'number' || typeof p.lat !== 'number' || typeof p.node !== 'number') continue;
    const place: Place = { id: p.id, name: p.name, kind: p.kind as PlaceKind, lon: p.lon, lat: p.lat, node: p.node };
    if (typeof p.area === 'string') place.area = p.area;
    if (Array.isArray(p.aliases)) place.aliases = p.aliases.filter((a): a is string => typeof a === 'string');
    out.push(place);
  }
  return out;
}

function fold(s: string): string {
  return s.normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase();
}

/** The routable lift & run network, decoded from the bundled dataset (schema 2). */
export class SkiNetwork {
  readonly nodes: Map<number, LonLat>;
  readonly edges: SkiEdge[];
  readonly regions: OfflineRegion[];
  readonly tours: Tour[];
  readonly places: Place[];
  readonly dataVersion: string;
  readonly generatedAt: string;
  readonly attribution: string;
  readonly bbox: [number, number, number, number];
  private readonly indexById = new Map<string, number>();
  private readonly outgoingByNode = new Map<number, number[]>();
  private readonly placeById = new Map<string, Place>();
  private readonly landmarkByNode = new Map<number, Place>();

  constructor(init: {
    nodes: Map<number, LonLat>;
    edges: SkiEdge[];
    regions?: OfflineRegion[];
    tours?: Tour[];
    places?: Place[];
    dataVersion?: string;
    generatedAt?: string;
    attribution?: string;
    bbox?: [number, number, number, number];
  }) {
    this.nodes = init.nodes;
    this.edges = init.edges;
    this.regions = init.regions ?? [];
    this.tours = init.tours ?? [];
    this.places = (init.places ?? []).filter((p) => init.nodes.has(p.node));
    for (const p of this.places) {
      this.placeById.set(p.id, p);
      // Huts win over passes when both are reached at the same point; villages never name a stop.
      const current = this.landmarkByNode.get(p.node);
      if (p.kind !== 'village' && (!current || (current.kind === 'pass' && p.kind === 'hut'))) this.landmarkByNode.set(p.node, p);
    }
    this.dataVersion = init.dataVersion ?? 'dev';
    this.generatedAt = init.generatedAt ?? '';
    this.attribution = init.attribution ?? '';
    this.bbox = init.bbox ?? [11.4, 46.2, 12.5, 46.88];
    init.edges.forEach((e, i) => {
      this.indexById.set(e.id, i);
      const list = this.outgoingByNode.get(e.from);
      if (list) list.push(i);
      else this.outgoingByNode.set(e.from, [i]);
    });
  }

  static fromJSON(raw: unknown): SkiNetwork {
    const d = raw as Record<string, unknown>;
    if (!d || typeof d !== 'object') throw new SkiDataError('Ski data is not a JSON object.');
    if (d.schema !== SUPPORTED_SCHEMA) {
      throw new SkiDataError(`The ski data uses schema ${String(d.schema)}, which this version can't read.`);
    }
    const nodes = new Map<number, LonLat>();
    for (const n of d.nodes as { id: number; lon: number; lat: number }[]) nodes.set(n.id, [n.lon, n.lat]);
    const edges: SkiEdge[] = [];
    for (const e of d.edges as Record<string, unknown>[]) {
      const kind = e.kind as EdgeKind;
      const geometry = e.geometry as LonLat[];
      if (!['lift', 'run', 'link', 'bus'].includes(kind) || !Array.isArray(geometry) || geometry.length < 2) {
        throw new SkiDataError(`The ski data contains an invalid entry (${String(e.id)}).`);
      }
      const difficulty = (DIFFICULTIES as readonly string[]).includes(e.difficulty as string)
        ? (e.difficulty as Difficulty)
        : undefined;
      const liftType = (LIFT_TYPES as readonly string[]).includes(e.liftType as string)
        ? (e.liftType as LiftType)
        : undefined;
      const edge: SkiEdge = {
        id: e.id as string,
        kind,
        from: e.from as number,
        to: e.to as number,
        lengthM: e.lengthM as number,
        geometry,
      };
      if (typeof e.name === 'string') edge.name = e.name;
      if (typeof e.ref === 'string') edge.ref = e.ref;
      if (difficulty) edge.difficulty = difficulty;
      if (liftType) edge.liftType = liftType;
      if (typeof e.durationS === 'number') edge.durationS = e.durationS;
      if (typeof e.area === 'string') edge.area = e.area;
      if (typeof e.osmId === 'number') edge.osmId = e.osmId;
      if (e.descent === true) edge.descent = true;
      if (typeof e.intervalS === 'number') edge.intervalS = e.intervalS;
      if (typeof e.note === 'string') edge.note = e.note;
      if (typeof e.fromStop === 'string') edge.fromStop = e.fromStop;
      if (typeof e.toStop === 'string') edge.toStop = e.toStop;
      edges.push(edge);
    }
    return new SkiNetwork({
      nodes,
      edges,
      regions: (d.regions as OfflineRegion[]) ?? [],
      tours: Array.isArray(d.tours) ? (d.tours as Tour[]).filter((t) => t && typeof t.id === 'string' && Array.isArray(t.waypoints)) : [],
      places: Array.isArray(d.places) ? decodePlaces(d.places) : [],
      dataVersion: String(d.dataVersion ?? 'dev'),
      generatedAt: String(d.generatedAt ?? ''),
      attribution: String(d.attribution ?? ''),
      bbox: d.bbox as [number, number, number, number],
    });
  }

  edgeIndex(id: string): number | undefined {
    return this.indexById.get(id);
  }

  edge(id: string): SkiEdge | undefined {
    const i = this.indexById.get(id);
    return i === undefined ? undefined : this.edges[i];
  }

  outgoingEdges(node: number): number[] {
    return this.outgoingByNode.get(node) ?? [];
  }

  place(id: string): Place | undefined {
    return this.placeById.get(id);
  }

  /** The hut or pass reached at a node, which names a stop there. Villages don't: their lift does. */
  landmarkAt(node: number): Place | undefined {
    return this.landmarkByNode.get(node);
  }

  nearestNode(p: LonLat, within = 400): { id: number; distance: number } | null {
    let best: { id: number; distance: number } | null = null;
    for (const [id, c] of this.nodes) {
      if (Math.abs(c[1] - p[1]) > 0.01 || Math.abs(c[0] - p[0]) > 0.015) continue;
      const d = distance(p, c);
      if (d <= within && (!best || d < best.distance || (d === best.distance && id < best.id))) best = { id, distance: d };
    }
    return best;
  }

  /** Case- and accent-insensitive search over lift and run names/refs (grouped per feature) and over
   * villages, passes and huts (by any of their names). Best matches first; a lift or run wins a tie. */
  search(query: string, limit = 40): SearchResult[] {
    const q = fold(query.trim());
    if (!q) return [];
    // Score: 0 = name starts with the query, 5 = name contains it, +10 per field after the name.
    const scoreOf = (fields: string[][]): number => {
      let score = Infinity;
      fields.forEach((hay, i) => {
        for (const h of hay) {
          const at = h ? fold(h).indexOf(q) : -1;
          if (at >= 0) score = Math.min(score, i * 10 + (at === 0 ? 0 : 5));
        }
      });
      return score;
    };
    const scored: { score: number; title: string; order: number; result: () => SearchResult }[] = [];
    this.searchFeatures(scoreOf).forEach(([score, title, make]) => scored.push({ score, title, order: 0, result: make }));
    for (const p of this.places) {
      const score = scoreOf([[p.name], p.aliases ?? [], [p.area ?? '']]);
      if (score === Infinity) continue;
      scored.push({
        score,
        title: p.name,
        order: 1,
        result: () => {
          const r: PlaceResult = { key: `place|${p.id}`, kind: p.kind, title: p.name, subtitle: placeSubtitle(this, p), place: p };
          if (p.area) r.area = p.area;
          return r;
        },
      });
    }
    return scored
      .sort((a, b) => a.score - b.score || a.order - b.order || a.title.localeCompare(b.title))
      .slice(0, limit)
      .map((s) => s.result());
  }

  private searchFeatures(scoreOf: (fields: string[][]) => number): [number, string, () => FeatureResult][] {
    const groups = new Map<string, { edges: SkiEdge[]; score: number }>();
    for (const e of this.edges) {
      if (e.kind === 'link' || e.kind === 'bus' || e.descent || !isNamed(e)) continue;
      const title = displayName(e);
      const score = scoreOf([[title], [e.ref ?? ''], [e.area ?? '']]);
      if (score === Infinity) continue;
      const key = `${e.kind}|${title}|${e.area ?? ''}`;
      const g = groups.get(key);
      if (g) g.edges.push(e);
      else groups.set(key, { edges: [e], score });
    }
    return [...groups.entries()].map(([key, g]): [number, string, () => FeatureResult] => [g.score, displayName(g.edges[0]!), () => {
        const primary = g.edges.reduce((a, b) => (b.lengthM > a.lengthM ? b : a));
        const total = g.edges.reduce((s, e) => s + e.lengthM, 0);
        const difficulty = maxDifficulty(g.edges.map((e) => e.difficulty));
        const parts: string[] = [];
        if (primary.kind === 'lift') parts.push(liftTypeName(primary.liftType));
        else parts.push(difficulty ? capitalize(COLOR_NAME[difficulty]) : 'Run');
        parts.push(formatDistance(total));
        if (primary.area) parts.push(primary.area);
        const result: FeatureResult = {
          key,
          kind: primary.kind,
          title: displayName(primary),
          subtitle: parts.join(' · '),
          edgeIDs: g.edges.map((e) => e.id),
          primaryEdgeID: primary.id,
        };
        if (primary.area) result.area = primary.area;
        if (difficulty) result.difficulty = difficulty;
        if (primary.liftType) result.liftType = primary.liftType;
        return result;
      }]);
  }
}
