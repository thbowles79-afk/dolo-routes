import { useEffect, useRef } from 'react';
import { formatDistance, formatDuration } from '../core/format';
import type { SkiNetwork } from '../core/network';
import type { DifficultyLimit, RouteStep, SkiAbility, Tour } from '../core/types';
import { planningErrorMessage } from '../core/types';
import { waypointTitle, type Planner } from '../state';
import { Plate } from './Common';
import { IconBookmark, IconClose, IconDown, IconInfo, IconLocate, IconLoop, IconShare, IconUp, Mark } from './Icons';

const LIMITS: { value: DifficultyLimit; label: string; color: string }[] = [
  { value: 'easy', label: 'Blue', color: 'var(--piste-blue)' },
  { value: 'intermediate', label: 'Red', color: 'var(--piste-red)' },
  { value: 'advanced', label: 'Black', color: 'var(--piste-black)' },
  { value: 'expert', label: 'All', color: 'var(--piste-orange)' },
];
const PACES: { value: SkiAbility; label: string }[] = [
  { value: 'relaxed', label: 'Relaxed' },
  { value: 'average', label: 'Average' },
  { value: 'sporty', label: 'Sporty' },
];
const NEXT_LIMIT: Record<DifficultyLimit, DifficultyLimit> = {
  easy: 'intermediate',
  intermediate: 'advanced',
  advanced: 'expert',
  expert: 'expert',
};

interface Props {
  net: SkiNetwork;
  planner: Planner;
  demo: boolean;
  expanded: boolean;
  onToggleExpanded: () => void;
  onFocusStep: (step: RouteStep) => void;
  /** Step shown highlighted on the map, if any. */
  highlightedStepId: number | null;
  onLocate: () => void;
  locating: boolean;
  onSave: () => void;
  onShare: () => void;
  onOpenSaved: () => void;
  onOpenAbout: () => void;
  onLoadTour: (tour: Tour) => void;
}

export function Panel(props: Props) {
  const { net, planner, demo } = props;
  const { waypoints, setWaypoints, prefs, setPrefs, result, route } = planner;
  const stepList = useRef<HTMLOListElement>(null);

  // Keep the picked step in view, also after the phone sheet shrinks (220 ms transition) to show the map.
  useEffect(() => {
    if (props.highlightedStepId === null) return;
    const t = setTimeout(() => stepList.current?.querySelector('[aria-current="true"]')?.scrollIntoView({ block: 'nearest' }), 250);
    return () => clearTimeout(t);
  }, [props.highlightedStepId]);

  const move = (i: number, d: -1 | 1) =>
    setWaypoints((w) => {
      const next = [...w];
      const [x] = next.splice(i, 1);
      next.splice(i + d, 0, x!);
      return next;
    });
  const remove = (i: number) => setWaypoints((w) => w.filter((_, j) => j !== i));
  const returnToStart = () =>
    setWaypoints((w) => {
      const first = w[0];
      if (!first) return w;
      const node = 'edge' in first ? net.edge(first.edge)?.from : first.node;
      return node === undefined ? w : [...w, { node }];
    });

  const skiM = route ? route.steps.filter((s) => s.kind === 'run').reduce((a, s) => a + s.lengthM, 0) : 0;
  const lifts = route ? route.steps.filter((s) => s.kind === 'lift').length : 0;

  return (
    <aside className={`panel${props.expanded ? ' is-expanded' : ''}`} aria-label="Route planner">
      <button
        type="button"
        className="sheet-handle"
        aria-expanded={props.expanded}
        aria-label={props.expanded ? 'Show less' : 'Show route details'}
        onClick={props.onToggleExpanded}
      />
      <header className="panel-head">
        <h1 className="wordmark">
          <Mark />
          Dolo Routes
        </h1>
        <div className="head-actions">
          <button type="button" className="icon-btn" aria-label="Saved routes" title="Saved routes" onClick={props.onOpenSaved}>
            <IconBookmark />
          </button>
          <button type="button" className="icon-btn" aria-label="About, data and safety" title="About" onClick={props.onOpenAbout}>
            <IconInfo />
          </button>
        </div>
      </header>
      {demo && (
        <p className="notice">
          Demo data: this build has a small made-up resort. Run the “Refresh ski data” workflow to load the real Dolomites.
        </p>
      )}

      <div className="panel-scroll">
        <section className="section" aria-labelledby="stops-title">
          <h2 className="section-title" id="stops-title">
            {waypoints.length ? planner.name : 'Plan a ski day'}
          </h2>
          {waypoints.length === 0 ? (
            <>
              <p className="hint">
                Tap a lift or run on the map, or search for one or for a village, pass or hut, to start. Add more stops and the
                planner fills in the lifts and runs in between.
              </p>
              <div className="btn-row" style={{ marginTop: 12 }}>
                <button type="button" className="btn" onClick={props.onLocate} disabled={props.locating}>
                  <IconLocate /> {props.locating ? 'Finding you…' : 'Start where I am'}
                </button>
              </div>
            </>
          ) : (
            <>
              <ol className="stops">
                {waypoints.map((w, i) => (
                  <li className="stop" key={`${i}-${'edge' in w ? w.edge : w.node}`}>
                    <span className="stop-no" aria-hidden="true">
                      {i + 1}
                    </span>
                    <span className="stop-name">{waypointTitle(net, w)}</span>
                    <span className="stop-actions">
                      <button type="button" className="icon-btn" aria-label={`Move stop ${i + 1} up`} disabled={i === 0} onClick={() => move(i, -1)}>
                        <IconUp />
                      </button>
                      <button
                        type="button"
                        className="icon-btn"
                        aria-label={`Move stop ${i + 1} down`}
                        disabled={i === waypoints.length - 1}
                        onClick={() => move(i, 1)}
                      >
                        <IconDown />
                      </button>
                      <button type="button" className="icon-btn" aria-label={`Remove stop ${i + 1}`} onClick={() => remove(i)}>
                        <IconClose />
                      </button>
                    </span>
                  </li>
                ))}
              </ol>
              <div className="btn-row">
                <button type="button" className="btn btn-quiet" onClick={returnToStart}>
                  <IconLoop /> Return to start
                </button>
                <button type="button" className="btn btn-quiet" onClick={planner.clear}>
                  Clear route
                </button>
              </div>
            </>
          )}
        </section>

        {result && !result.ok && (
          <section className="section">
            <div className="callout" role="alert">
              <p>{planningErrorMessage(result.error)}</p>
              {result.error.kind === 'unreachable' && (
                <div className="btn-row">
                  {prefs.maxDifficulty !== 'expert' && (
                    <button type="button" className="btn" onClick={() => setPrefs((p) => ({ ...p, maxDifficulty: NEXT_LIMIT[p.maxDifficulty] }))}>
                      Allow harder runs
                    </button>
                  )}
                  {prefs.avoidDragLifts && (
                    <button type="button" className="btn" onClick={() => setPrefs((p) => ({ ...p, avoidDragLifts: false }))}>
                      Allow drag lifts
                    </button>
                  )}
                </div>
              )}
            </div>
          </section>
        )}

        {waypoints.length === 1 && (
          <section className="section">
            <p className="hint">Add another stop: tap a lift or run, or use Return to start for a loop.</p>
          </section>
        )}

        {route && (
          <section className="section" aria-labelledby="route-title">
            <h2 className="visually-hidden" id="route-title">
              Route
            </h2>
            <dl className="summary">
              <div>
                <dt>total</dt>
                <dd>{formatDuration(route.totalSeconds)}</dd>
              </div>
              <div>
                <dt>{lifts === 1 ? 'lift' : 'lifts'}</dt>
                <dd>{lifts}</dd>
              </div>
              <div>
                <dt>skiing</dt>
                <dd>{formatDistance(skiM)}</dd>
              </div>
            </dl>
            <ol ref={stepList} className="steps" aria-label="Steps" style={{ marginTop: 16 }}>
              {route.steps.map((s) => (
                <li className="step" key={s.id}>
                  <Plate kind={s.kind} difficulty={s.difficulty} number={s.id + 1} />
                  <button
                    type="button"
                    className="step-focus step-text"
                    aria-current={s.id === props.highlightedStepId ? 'true' : undefined}
                    onClick={() => props.onFocusStep(s)}
                  >
                    <span className="step-instruction" style={{ display: 'block' }}>
                      {s.instruction}
                    </span>
                    <span className="step-detail" style={{ display: 'block' }}>
                      {s.detail}
                    </span>
                  </button>
                </li>
              ))}
            </ol>
          </section>
        )}

        {waypoints.length === 0 && net.tours.length > 0 && (
          <section className="section" aria-labelledby="tours-title">
            <h2 className="section-title" id="tours-title">
              Ready-made tours
            </h2>
            <ul className="tours">
              {net.tours.map((t) => (
                <li key={t.id}>
                  <button type="button" className="tour" onClick={() => props.onLoadTour(t)}>
                    <span className="tour-name">{t.name}</span>
                    <span className="tour-description">{t.description}</span>
                  </button>
                </li>
              ))}
            </ul>
          </section>
        )}

        <section className="section prefs" aria-labelledby="prefs-title">
          <h2 className="section-title" id="prefs-title">
            Hardest runs
          </h2>
          <div className="segmented" role="group" aria-labelledby="prefs-title">
            {LIMITS.map((l) => (
              <button
                key={l.value}
                type="button"
                aria-pressed={prefs.maxDifficulty === l.value}
                onClick={() => setPrefs((p) => ({ ...p, maxDifficulty: l.value }))}
              >
                <span className="dot" style={{ background: l.color }} aria-hidden="true" />
                {l.label}
              </button>
            ))}
          </div>
          <h2 className="section-title" id="pace-title" style={{ marginTop: 6 }}>
            Pace
          </h2>
          <div className="segmented" role="group" aria-labelledby="pace-title">
            {PACES.map((p) => (
              <button
                key={p.value}
                type="button"
                aria-pressed={prefs.ability === p.value}
                onClick={() => setPrefs((x) => ({ ...x, ability: p.value }))}
              >
                {p.label}
              </button>
            ))}
          </div>
          <div className="prefs-row">
            <label className="check">
              <input
                type="checkbox"
                checked={prefs.avoidDragLifts}
                onChange={(e) => setPrefs((p) => ({ ...p, avoidDragLifts: e.target.checked }))}
              />
              Avoid drag lifts
            </label>
            <label className="check">
              <input
                type="checkbox"
                checked={prefs.allowFreeride}
                onChange={(e) => setPrefs((p) => ({ ...p, allowFreeride: e.target.checked }))}
              />
              Allow freeride routes
            </label>
            <label className="check">
              <input
                type="checkbox"
                checked={prefs.useSkiBuses === true}
                onChange={(e) => setPrefs((p) => ({ ...p, useSkiBuses: e.target.checked }))}
              />
              Use ski buses
            </label>
          </div>
          {prefs.avoidedEdgeIDs.length > 0 && (
            <div className="chips" aria-label="Avoided lifts and runs">
              {prefs.avoidedEdgeIDs.map((id) => {
                const e = net.edge(id);
                return (
                  <span className="chip" key={id}>
                    Avoiding {e ? (e.name || e.ref || 'unnamed') : id}
                    <button
                      type="button"
                      className="icon-btn"
                      style={{ width: 26, height: 26 }}
                      aria-label="Allow again"
                      onClick={() => setPrefs((p) => ({ ...p, avoidedEdgeIDs: p.avoidedEdgeIDs.filter((x) => x !== id) }))}
                    >
                      <IconClose width={16} height={16} />
                    </button>
                  </span>
                );
              })}
            </div>
          )}
          <p className="hint" style={{ fontSize: '0.84rem' }}>
            Runs without a difficulty on OpenStreetMap count as red. Stops you pick yourself are always allowed.
          </p>
        </section>
      </div>

      <div className="panel-actions">
        <button type="button" className="btn" onClick={props.onSave} disabled={!route}>
          <IconBookmark /> {planner.savedId ? 'Update' : 'Save'}
        </button>
        <button type="button" className="btn btn-primary" onClick={props.onShare} disabled={!route}>
          <IconShare /> Share
        </button>
      </div>
    </aside>
  );
}
