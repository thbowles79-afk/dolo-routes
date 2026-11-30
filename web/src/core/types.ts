// Shared model. Mirrors Packages/SkiCore (Swift) and the dataset written by tools/skidata/skidata/export.py.

export type LonLat = [number, number];

export type EdgeKind = 'lift' | 'run' | 'link' | 'bus';

export const DIFFICULTIES = ['novice', 'easy', 'intermediate', 'advanced', 'expert', 'freeride'] as const;
export type Difficulty = (typeof DIFFICULTIES)[number];

export const LIFT_TYPES = [
  'cable_car',
  'gondola',
  'mixed_lift',
  'chair_lift',
  'drag_lift',
  't-bar',
  'j-bar',
  'platter',
  'rope_tow',
  'magic_carpet',
] as const;
export type LiftType = (typeof LIFT_TYPES)[number];

export interface SkiEdge {
  id: string;
  kind: EdgeKind;
  from: number;
  to: number;
  name?: string;
  ref?: string;
  difficulty?: Difficulty;
  liftType?: LiftType;
  lengthM: number;
  durationS?: number;
  area?: string;
  osmId?: number;
  /** A two-way lift (gondola, cable car) ridden from top to bottom. */
  descent?: boolean;
  /** Ski buses only: seconds between buses, a ticket note, and the stop names. */
  intervalS?: number;
  note?: string;
  fromStop?: string;
  toStop?: string;
  geometry: LonLat[];
}

export interface OfflineRegion {
  id: string;
  name: string;
  bbox: [number, number, number, number];
  minZoom: number;
  maxZoom: number;
  tileCount: number;
  estimatedBytes: number;
}

export type Waypoint = { node: number } | { edge: string };

export type DifficultyLimit = 'easy' | 'intermediate' | 'advanced' | 'expert';
export type SkiAbility = 'relaxed' | 'average' | 'sporty';

export interface RoutePreferences {
  maxDifficulty: DifficultyLimit;
  ability: SkiAbility;
  avoidDragLifts: boolean;
  allowFreeride: boolean;
  avoidedEdgeIDs: string[];
  /** Ski buses are only used when this is true (route links omit it when false). */
  useSkiBuses?: boolean;
}

/** A ready-made tour from the dataset (tools/skidata/data/tours.json), loaded as an editable route. */
export interface Tour {
  id: string;
  name: string;
  description: string;
  waypoints: Waypoint[];
  /** The least the tour needs: loading it raises the skier's limits to these. */
  prefs: { maxDifficulty?: DifficultyLimit; useSkiBuses?: boolean };
}

export type PlaceKind = 'village' | 'pass' | 'hut';

/** A village, mountain pass or hut (rifugio, mountain restaurant) from the dataset's optional `places` key.
 * `node` is where a route reaches it: a lift's valley station for villages, the nearest lift station or
 * run point for passes and huts. */
export interface Place {
  id: string;
  name: string;
  kind: PlaceKind;
  lon: number;
  lat: number;
  node: number;
  area?: string;
  /** Names in other languages (German, Italian, Ladin), for search. */
  aliases?: string[];
}

export const DEFAULT_PREFERENCES: RoutePreferences = {
  maxDifficulty: 'intermediate',
  ability: 'average',
  avoidDragLifts: false,
  allowFreeride: false,
  avoidedEdgeIDs: [],
};

export type StepKind = 'lift' | 'run' | 'transfer' | 'bus';

export interface RouteStep {
  id: number;
  kind: StepKind;
  title: string;
  instruction: string;
  detail: string;
  difficulty?: Difficulty;
  liftType?: LiftType;
  area?: string;
  edgeIDs: string[];
  lengthM: number;
  seconds: number;
  geometry: LonLat[];
}

export interface PlannedRoute {
  waypoints: Waypoint[];
  preferences: RoutePreferences;
  edgeIDs: string[];
  steps: RouteStep[];
  totalSeconds: number;
}

export type PlanningError =
  | { kind: 'notEnoughWaypoints' }
  | { kind: 'unknownWaypoint'; id: string }
  | { kind: 'unreachable'; stop: number };

export function planningErrorMessage(e: PlanningError): string {
  switch (e.kind) {
    case 'notEnoughWaypoints':
      return 'Pick a start and at least one more stop.';
    case 'unknownWaypoint':
      return 'One of the stops no longer exists in the ski data. Remove it and pick it again.';
    case 'unreachable':
      return `No connection to stop ${e.stop + 1} with the current settings. Try allowing harder runs or drag lifts.`;
  }
}

export function isEdgeWaypoint(w: Waypoint): w is { edge: string } {
  return 'edge' in w;
}

export function sameWaypoint(a: Waypoint, b: Waypoint): boolean {
  return isEdgeWaypoint(a) ? isEdgeWaypoint(b) && a.edge === b.edge : !isEdgeWaypoint(b) && a.node === b.node;
}
