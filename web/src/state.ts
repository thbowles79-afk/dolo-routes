import { useCallback, useEffect, useMemo, useState } from 'react';
import { bboxOf } from './core/geo';
import { displayName, type SkiNetwork } from './core/network';
import { plan, routeCoordinates, type PlanResult } from './core/planner';
import { encodeRouteLink, type RouteLink } from './core/routeLink';
import { prefsForTour } from './core/tours';
import type { LonLat, RoutePreferences, Tour, Waypoint } from './core/types';
import { DEFAULT_PREFERENCES } from './core/types';

const PREFS_KEY = 'dolo.preferences.v1';
const ROUTES_KEY = 'dolo.savedRoutes.v1';

function read<T>(key: string, fallback: T): T {
  try {
    const raw = localStorage.getItem(key);
    return raw ? ({ ...fallback, ...JSON.parse(raw) } as T) : fallback;
  } catch {
    return fallback;
  }
}

function write(key: string, value: unknown): boolean {
  try {
    localStorage.setItem(key, JSON.stringify(value));
    return true;
  } catch {
    return false;
  }
}

/** Stop title shown in lists: the lift/run name, the hut or pass there, or the feature that starts at a map point. */
export function waypointTitle(net: SkiNetwork, w: Waypoint): string {
  if ('edge' in w) {
    const e = net.edge(w.edge);
    return e ? displayName(e) : 'Unknown stop';
  }
  const landmark = net.landmarkAt(w.node);
  if (landmark) return landmark.name;
  const starting = net.outgoingEdges(w.node).map((i) => net.edges[i]!);
  const named = starting.find((e) => e.kind !== 'link' && e.kind !== 'bus' && (e.name || e.ref));
  return named ? `At ${displayName(named)}` : 'Map point';
}

export function waypointCoordinate(net: SkiNetwork, w: Waypoint): LonLat | undefined {
  return 'edge' in w ? net.edge(w.edge)?.geometry[0] : net.nodes.get(w.node);
}

export function usePlanner(net: SkiNetwork, initial: RouteLink | null = null) {
  const [waypoints, setWaypoints] = useState<Waypoint[]>(() => initial?.w ?? []);
  const [prefs, setPrefsState] = useState<RoutePreferences>(
    () => initial?.p ?? { ...read(PREFS_KEY, DEFAULT_PREFERENCES), avoidedEdgeIDs: [] },
  );
  const [name, setName] = useState<string | null>(initial?.n ?? null);
  const [savedId, setSavedId] = useState<string | null>(null);

  const setPrefs = useCallback((update: (p: RoutePreferences) => RoutePreferences) => {
    setPrefsState((p) => {
      const next = update(p);
      write(PREFS_KEY, { ...next, avoidedEdgeIDs: [] }); // avoidances are per route
      return next;
    });
  }, []);

  const result: PlanResult | null = useMemo(
    () => (waypoints.length >= 2 ? plan(net, waypoints, prefs) : null),
    [net, waypoints, prefs],
  );
  const route = result?.ok ? result.route : null;
  const routeCoords = useMemo(() => (route ? routeCoordinates(route) : []), [route]);
  const stopCoords = useMemo(
    () => waypoints.map((w) => waypointCoordinate(net, w)).filter((c): c is LonLat => Boolean(c)),
    [net, waypoints],
  );

  const defaultName = waypoints[0] ? `From ${waypointTitle(net, waypoints[0]).replace(/^At /, '')}` : 'My route';
  const displayRouteName = name ?? defaultName;

  const link: RouteLink = useMemo(
    () => ({ v: 1, w: waypoints, p: prefs, d: net.dataVersion, ...(name ? { n: name } : {}) }),
    [waypoints, prefs, net.dataVersion, name],
  );
  const encodedLink = useMemo(() => (waypoints.length ? encodeRouteLink(link) : ''), [link, waypoints.length]);

  // Keep the URL in sync, so reload and "copy address" always reproduce the current plan.
  useEffect(() => {
    const url = new URL(window.location.href);
    url.hash = encodedLink ? `r=${encodedLink}` : '';
    const next = url.hash ? url.toString() : url.toString().replace(/#$/, '');
    if (next !== window.location.href) history.replaceState(null, '', next);
  }, [encodedLink]);

  const routeBBox = useMemo(() => bboxOf(routeCoords.length ? routeCoords : stopCoords), [routeCoords, stopCoords]);

  return {
    waypoints,
    setWaypoints,
    prefs,
    setPrefs,
    result,
    route,
    routeCoords,
    stopCoords,
    routeBBox,
    name: displayRouteName,
    hasCustomName: name !== null,
    setName,
    savedId,
    setSavedId,
    encodedLink,
    load(l: RouteLink, savedRouteId: string | null = null) {
      setWaypoints(l.w);
      setPrefsState(l.p);
      setName(l.n ?? null);
      setSavedId(savedRouteId);
    },
    /** A ready-made tour as a new, editable route: its stops, its name, and the limits it needs. */
    loadTour(tour: Tour) {
      setWaypoints(tour.waypoints);
      setPrefsState((p) => prefsForTour(p, tour));
      setName(tour.name);
      setSavedId(null);
    },
    clear() {
      setWaypoints([]);
      setName(null);
      setSavedId(null);
      setPrefsState((p) => ({ ...p, avoidedEdgeIDs: [] }));
    },
  };
}

export type Planner = ReturnType<typeof usePlanner>;

export interface SavedRoute {
  id: string;
  name: string;
  createdAt: string;
  updatedAt: string;
  link: RouteLink;
  totalSeconds: number;
  lifts: number;
  skiM: number;
}

export function useSavedRoutes() {
  const [routes, setRoutes] = useState<SavedRoute[]>(() => {
    try {
      const raw = localStorage.getItem(ROUTES_KEY);
      return raw ? (JSON.parse(raw) as SavedRoute[]) : [];
    } catch {
      return [];
    }
  });

  const persist = useCallback((next: SavedRoute[]) => {
    setRoutes(next);
    const ok = write(ROUTES_KEY, next);
    // Ask the browser not to evict our data under storage pressure (best effort).
    void navigator.storage?.persist?.();
    return ok;
  }, []);

  return {
    routes,
    save(entry: Omit<SavedRoute, 'createdAt' | 'updatedAt'>): boolean {
      const now = new Date().toISOString();
      const existing = routes.find((r) => r.id === entry.id);
      const saved: SavedRoute = { ...entry, createdAt: existing?.createdAt ?? now, updatedAt: now };
      return persist([saved, ...routes.filter((r) => r.id !== entry.id)]);
    },
    remove(id: string) {
      persist(routes.filter((r) => r.id !== id));
    },
  };
}

export function useIsDesktop(): boolean {
  const query = '(min-width: 900px)';
  const [match, setMatch] = useState(() => window.matchMedia(query).matches);
  useEffect(() => {
    const mq = window.matchMedia(query);
    const on = () => setMatch(mq.matches);
    mq.addEventListener('change', on);
    return () => mq.removeEventListener('change', on);
  }, []);
  return match;
}

const VERSION_CHECK_MS = 30 * 60_000;

/**
 * True once ski data newer than the loaded network has been deployed. Checked on load, when the tab comes back
 * into view or online, and every 30 minutes, so a planner left open across an update doesn't keep routing on
 * the old network without saying so.
 */
export function useNewerSkiData(dataVersion: string): boolean {
  const [newer, setNewer] = useState(false);
  useEffect(() => {
    let stopped = false;
    const check = async () => {
      if (stopped || document.visibilityState !== 'visible' || !navigator.onLine) return;
      const res = await fetch('data/version.json', { cache: 'no-cache' }).catch(() => null);
      const latest: unknown = res?.ok ? await res.json().catch(() => null) : null;
      const version = latest && typeof latest === 'object' && 'dataVersion' in latest ? latest.dataVersion : null;
      if (!stopped && typeof version === 'string' && version !== dataVersion) setNewer(true);
    };
    void check();
    const timer = setInterval(() => void check(), VERSION_CHECK_MS);
    const onChange = () => void check();
    document.addEventListener('visibilitychange', onChange);
    window.addEventListener('online', onChange);
    return () => {
      stopped = true;
      clearInterval(timer);
      document.removeEventListener('visibilitychange', onChange);
      window.removeEventListener('online', onChange);
    };
  }, [dataVersion]);
  return newer;
}
