import { formatDistance, formatDuration } from './format';
import type { SkiNetwork } from './network';
import { capitalize, colorName, displayName, isNamed, liftTypeName, maxDifficulty } from './network';
import { edgeSeconds, lenient } from './cost';
import type { LonLat, RouteStep, SkiAbility, SkiEdge, StepKind } from './types';

export const ABSORB_LINKS_SHORTER_THAN_M = 60;

interface Draft {
  kind: StepKind;
  key: string | null;
  edges: SkiEdge[];
  seconds: number;
  lengthM: number;
  geometry: LonLat[];
}

function add(d: Draft, e: SkiEdge, seconds: number): void {
  d.edges.push(e);
  d.seconds += seconds;
  d.lengthM += e.lengthM;
  const last = d.geometry[d.geometry.length - 1];
  const first = e.geometry[0];
  const skipFirst = last && first && last[0] === first[0] && last[1] === first[1];
  d.geometry.push(...(skipFirst ? e.geometry.slice(1) : e.geometry));
}

function runKey(e: SkiEdge): string {
  if (e.name) return `n:${e.name}`;
  if (e.ref) return `r:${e.ref}`;
  return 'unnamed';
}

function mainEdge(d: Draft): SkiEdge | undefined {
  if (d.kind === 'lift') return d.edges.find((e) => e.kind === 'lift');
  if (d.kind === 'bus') return d.edges.find((e) => e.kind === 'bus');
  if (d.kind === 'run') return d.edges.find((e) => e.kind === 'run');
  return d.edges[0];
}

/**
 * Collapses an edge path into human-sized steps (same rules as RouteStepBuilder in Swift):
 * lifts are single steps, consecutive segments of the same run merge, short links fold into
 * the next step, longer ones become "Walk" steps.
 */
export function buildSteps(net: SkiNetwork, edgeIndices: number[], ability: SkiAbility = 'average'): RouteStep[] {
  const timing = lenient(ability);
  const drafts: Draft[] = [];
  let carried: [SkiEdge, number][] = [];

  for (const ei of edgeIndices) {
    const e = net.edges[ei]!;
    const secs = edgeSeconds(e, timing) ?? 0;
    if (e.kind === 'link' && e.lengthM < ABSORB_LINKS_SHORTER_THAN_M) {
      carried.push([e, secs]);
      continue;
    }
    const kind: StepKind = e.kind === 'link' ? 'transfer' : e.kind;
    const key = kind === 'run' ? runKey(e) : kind === 'transfer' ? 'walk' : null;
    const last = drafts[drafts.length - 1];
    let target: Draft;
    if (kind !== 'lift' && kind !== 'bus' && last && last.kind === kind && last.key === key) {
      target = last;
    } else {
      target = { kind, key, edges: [], seconds: 0, lengthM: 0, geometry: [] };
      drafts.push(target);
    }
    for (const [ce, cs] of carried) add(target, ce, cs);
    add(target, e, secs);
    carried = [];
  }
  if (carried.length > 0) {
    let target = drafts[drafts.length - 1];
    if (!target) {
      target = { kind: 'transfer', key: 'walk', edges: [], seconds: 0, lengthM: 0, geometry: [] };
      drafts.push(target);
    }
    for (const [ce, cs] of carried) add(target, ce, cs);
  }

  const titles = drafts.map((d) => (d.kind === 'transfer' ? 'Walk' : mainEdge(d) ? displayName(mainEdge(d)!) : 'Step'));
  return drafts.map((d, i) => makeStep(i, d, titles[i]!, titles[i + 1]));
}

function makeStep(id: number, d: Draft, title: string, nextTitle: string | undefined): RouteStep {
  const main = mainEdge(d);
  const base = { id, title, edgeIDs: d.edges.map((e) => e.id), lengthM: d.lengthM, seconds: d.seconds, geometry: d.geometry };
  switch (d.kind) {
    case 'lift': {
      const typeName = liftTypeName(main?.liftType);
      const down = main?.descent ? ' down' : '';
      const rideTitle = main?.name ? `${title}${down} (${typeName.toLowerCase()})` : `${title}${down}`;
      const step: RouteStep = {
        ...base,
        kind: 'lift',
        instruction: `Ride ${rideTitle}`,
        detail: `${typeName} · ${formatDuration(d.seconds)}`,
      };
      if (main?.liftType) step.liftType = main.liftType;
      if (main?.area) step.area = main.area;
      return step;
    }
    case 'run': {
      const difficulty = maxDifficulty(d.edges.map((e) => e.difficulty));
      const color = difficulty ? capitalize(colorName(difficulty)) : 'Unmarked';
      const named = main ? isNamed(main) : false;
      const step: RouteStep = {
        ...base,
        kind: 'run',
        instruction: named ? `Ski ${title} (${color.toLowerCase()})` : `Ski the ${color.toLowerCase()} run`,
        detail: `${color} · ${formatDistance(d.lengthM)} · ${formatDuration(d.seconds)}`,
      };
      if (difficulty) step.difficulty = difficulty;
      if (main?.area) step.area = main.area;
      return step;
    }
    case 'bus': {
      // Typical times from the curated timetable: always tell people to check it.
      const parts = [
        main?.fromStop ? `From ${main.fromStop}` : undefined,
        `${formatDuration(main?.durationS ?? 0)} ride`,
        main?.intervalS ? `about every ${formatDuration(main.intervalS)}` : undefined,
        main?.note,
        'check the timetable',
      ];
      return {
        ...base,
        kind: 'bus',
        instruction: main?.toStop ? `Take ${title} to ${main.toStop}` : `Take ${title}`,
        detail: parts.filter((x): x is string => Boolean(x)).join(' · '),
      };
    }
    case 'transfer': {
      const dist = formatDistance(d.lengthM);
      return {
        ...base,
        kind: 'transfer',
        title: nextTitle ? `Walk to ${nextTitle}` : 'Walk',
        instruction: nextTitle ? `Walk or skate ${dist} to ${nextTitle}` : `Walk or skate ${dist}`,
        detail: `${dist} · ${formatDuration(d.seconds)}`,
      };
    }
  }
}

export function shareText(name: string, steps: RouteStep[], totalSeconds: number): string {
  const lines = [`${name} — ${formatDuration(totalSeconds)}`];
  steps.forEach((s, i) => lines.push(`${i + 1}. ${s.instruction} — ${s.detail}`));
  lines.push('Planned with Dolo Routes · Data © OpenStreetMap contributors');
  return lines.join('\n');
}
