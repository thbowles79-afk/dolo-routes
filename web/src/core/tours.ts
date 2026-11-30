import type { DifficultyLimit, RoutePreferences, Tour } from './types';

const ORDER: DifficultyLimit[] = ['easy', 'intermediate', 'advanced', 'expert'];

/**
 * The skier's preferences raised to what a tour needs: a harder difficulty limit if the tour needs one, and ski
 * buses on if it uses them. Nothing is lowered, and pace and the other settings stay. Same rule as
 * RoutePreferences.applying(_:) in Swift.
 */
export function prefsForTour(p: RoutePreferences, tour: Tour): RoutePreferences {
  const next: RoutePreferences = { ...p, avoidedEdgeIDs: [] };
  const need = tour.prefs.maxDifficulty;
  if (need && ORDER.indexOf(need) > ORDER.indexOf(p.maxDifficulty)) next.maxDifficulty = need;
  if (tour.prefs.useSkiBuses) next.useSkiBuses = true;
  return next;
}
