import { DIFFICULTY_RANK, isDragLift } from './network';
import type { DifficultyLimit, LiftType, RoutePreferences, SkiAbility, SkiEdge } from './types';

// Cost model: expected seconds per edge. Mirrors tools/skidata/skidata/routing.py and
// Packages/SkiCore/Sources/SkiCore/CostModel.swift; golden fixtures keep all three in sync.

const LIFT_SPEED: Record<LiftType, number> = {
  cable_car: 10.0,
  gondola: 5.5,
  mixed_lift: 5.0,
  chair_lift: 4.0,
  drag_lift: 3.0,
  't-bar': 3.0,
  'j-bar': 3.0,
  platter: 3.0,
  rope_tow: 2.0,
  magic_carpet: 0.8,
};
const LIFT_WAIT: Record<LiftType, number> = {
  cable_car: 300,
  gondola: 120,
  mixed_lift: 120,
  chair_lift: 90,
  drag_lift: 60,
  't-bar': 60,
  'j-bar': 60,
  platter: 60,
  rope_tow: 30,
  magic_carpet: 30,
};
const RUN_SPEED = { novice: 6.0, easy: 7.0, intermediate: 6.5, advanced: 5.5, expert: 4.5, freeride: 4.0 } as const;
const UNKNOWN_RUN_SPEED = 6.0;
const ABILITY: Record<SkiAbility, number> = { relaxed: 0.7, average: 1.0, sporty: 1.3 };
const LIMIT_RANK: Record<DifficultyLimit, number> = { easy: 1, intermediate: 2, advanced: 3, expert: 4 };
const UNKNOWN_DIFFICULTY_RANK = 2; // unknown pistes are filtered like reds
// Riding a gondola down is allowed but should only win when skiing isn't possible or is much slower.
const DESCENT_PENALTY = 300.0;
const WALK_SPEED = 1.2;
const LINK_PENALTY = 20.0;

export function lenient(ability: SkiAbility): RoutePreferences {
  return { maxDifficulty: 'expert', ability, avoidDragLifts: false, allowFreeride: true, avoidedEdgeIDs: [], useSkiBuses: true };
}

/** Seconds to traverse an edge, or null if the preferences forbid it. */
export function edgeSeconds(e: SkiEdge, p: RoutePreferences, avoided?: Set<string>): number | null {
  if ((avoided ?? new Set(p.avoidedEdgeIDs)).has(e.id)) return null;
  switch (e.kind) {
    case 'lift': {
      if (p.avoidDragLifts && isDragLift(e.liftType)) return null;
      const ride = e.durationS && e.durationS > 0 ? e.durationS : e.lengthM / (e.liftType ? LIFT_SPEED[e.liftType] : 4.0);
      return ride + (e.liftType ? LIFT_WAIT[e.liftType] : 90) + (e.descent ? DESCENT_PENALTY : 0);
    }
    case 'run': {
      if (e.difficulty === 'freeride') {
        if (!p.allowFreeride) return null;
      } else if ((e.difficulty ? DIFFICULTY_RANK[e.difficulty] : UNKNOWN_DIFFICULTY_RANK) > LIMIT_RANK[p.maxDifficulty]) {
        return null;
      }
      return e.lengthM / ((e.difficulty ? RUN_SPEED[e.difficulty] : UNKNOWN_RUN_SPEED) * ABILITY[p.ability]);
    }
    case 'link':
      return e.lengthM / WALK_SPEED + LINK_PENALTY;
    case 'bus':
      if (!p.useSkiBuses) return null;
      // Ride time plus the expected wait: half the time between buses.
      return (e.durationS ?? 0) + (e.intervalS ?? 0) / 2;
  }
}
