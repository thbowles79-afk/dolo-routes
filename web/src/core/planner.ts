import type { SkiNetwork } from './network';
import { edgeSeconds, lenient } from './cost';
import { buildSteps } from './steps';
import type { PlannedRoute, PlanningError, RoutePreferences, Waypoint } from './types';

export { edgeSeconds, lenient } from './cost';

/** Binary min-heap ordered by (cost, node): the same tie-break as Python's heapq and SkiCore. */
class MinHeap {
  private items: [number, number][] = [];
  get size(): number {
    return this.items.length;
  }
  private less(a: number, b: number): boolean {
    const x = this.items[a]!;
    const y = this.items[b]!;
    return x[0] < y[0] || (x[0] === y[0] && x[1] < y[1]);
  }
  private swap(a: number, b: number): void {
    const t = this.items[a]!;
    this.items[a] = this.items[b]!;
    this.items[b] = t;
  }
  push(cost: number, node: number): void {
    this.items.push([cost, node]);
    let i = this.items.length - 1;
    while (i > 0) {
      const parent = (i - 1) >> 1;
      if (!this.less(i, parent)) break;
      this.swap(i, parent);
      i = parent;
    }
  }
  pop(): [number, number] | undefined {
    if (this.items.length === 0) return undefined;
    this.swap(0, this.items.length - 1);
    const top = this.items.pop();
    let i = 0;
    for (;;) {
      const l = 2 * i + 1;
      const r = l + 1;
      let smallest = i;
      if (l < this.items.length && this.less(l, smallest)) smallest = l;
      if (r < this.items.length && this.less(r, smallest)) smallest = r;
      if (smallest === i) break;
      this.swap(i, smallest);
      i = smallest;
    }
    return top;
  }
}

export function shortestPath(net: SkiNetwork, source: number, target: number, p: RoutePreferences): number[] | null {
  if (source === target) return [];
  const avoided = new Set(p.avoidedEdgeIDs);
  const dist = new Map<number, number>([[source, 0]]);
  const prev = new Map<number, number>();
  const heap = new MinHeap();
  heap.push(0, source);
  while (heap.size > 0) {
    const [d, v] = heap.pop()!;
    if (v === target) break;
    if (d > (dist.get(v) ?? Infinity)) continue;
    for (const ei of net.outgoingEdges(v)) {
      const e = net.edges[ei]!;
      const c = edgeSeconds(e, p, avoided);
      if (c === null) continue;
      const nd = d + c;
      if (nd < (dist.get(e.to) ?? Infinity)) {
        dist.set(e.to, nd);
        prev.set(e.to, ei);
        heap.push(nd, e.to);
      }
    }
  }
  if (!prev.has(target)) return null;
  const path: number[] = [];
  let v = target;
  while (v !== source) {
    const ei = prev.get(v);
    if (ei === undefined) return null;
    path.push(ei);
    v = net.edges[ei]!.from;
  }
  return path.reverse();
}

export type PlanResult = { ok: true; route: PlannedRoute } | { ok: false; error: PlanningError };

/** Fastest route through the waypoints in order. Edge waypoints are always ridden/skied. */
export function plan(net: SkiNetwork, waypoints: Waypoint[], p: RoutePreferences): PlanResult {
  if (waypoints.length < 2) return { ok: false, error: { kind: 'notEnoughWaypoints' } };
  const route: number[] = [];
  let current: number | undefined;
  for (let i = 0; i < waypoints.length; i++) {
    const w = waypoints[i]!;
    let target: number;
    let edgeIndex: number | undefined;
    if ('edge' in w) {
      edgeIndex = net.edgeIndex(w.edge);
      if (edgeIndex === undefined) return { ok: false, error: { kind: 'unknownWaypoint', id: w.edge } };
      target = net.edges[edgeIndex]!.from;
    } else {
      if (!net.nodes.has(w.node)) return { ok: false, error: { kind: 'unknownWaypoint', id: String(w.node) } };
      target = w.node;
    }
    if (current !== undefined) {
      const leg = shortestPath(net, current, target, p);
      if (leg === null) return { ok: false, error: { kind: 'unreachable', stop: i } };
      route.push(...leg);
    }
    if (edgeIndex !== undefined) {
      route.push(edgeIndex);
      current = net.edges[edgeIndex]!.to;
    } else {
      current = target;
    }
  }
  const timing = lenient(p.ability);
  const total = route.reduce((s, ei) => s + (edgeSeconds(net.edges[ei]!, timing) ?? 0), 0);
  return {
    ok: true,
    route: {
      waypoints,
      preferences: p,
      edgeIDs: route.map((ei) => net.edges[ei]!.id),
      steps: buildSteps(net, route, p.ability),
      totalSeconds: total,
    },
  };
}

export function routeCoordinates(route: PlannedRoute): [number, number][] {
  const out: [number, number][] = [];
  for (const s of route.steps) {
    for (const c of s.geometry) {
      const last = out[out.length - 1];
      if (!last || last[0] !== c[0] || last[1] !== c[1]) out.push(c);
    }
  }
  return out;
}
