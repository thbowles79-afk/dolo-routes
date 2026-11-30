import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { bboxOf } from './core/geo';
import { displayName, isPlaceResult, SkiNetwork } from './core/network';
import { linkFromHash, type RouteLink } from './core/routeLink';
import type { Place, PlannedRoute, RouteStep } from './core/types';
import { SkiMap, type FocusRequest } from './map/SkiMap';
import { useIsDesktop, useNewerSkiData, usePlanner, useSavedRoutes } from './state';
import { Toast, UpdateBanner } from './ui/Common';
import { AboutDialog, SaveDialog, SavedDialog, SearchDialog, ShareDialog } from './ui/Dialogs';
import { FeatureCard, PlaceCard } from './ui/FeatureCard';
import { IconBookmark, IconInfo, IconSearch } from './ui/Icons';
import { Panel } from './ui/Panel';

type Load = { status: 'loading' } | { status: 'ready'; net: SkiNetwork; demo: boolean } | { status: 'error'; message: string };

/** JSON or null: missing files and hosts that answer every path with index.html both count as "not there". */
async function fetchJSON(url: string): Promise<unknown> {
  const res = await fetch(url).catch(() => null);
  if (!res?.ok || !(res.headers.get('content-type') ?? '').includes('json')) return null;
  return res.json().catch(() => null);
}

async function loadNetwork(): Promise<{ net: SkiNetwork; demo: boolean }> {
  const real = await fetchJSON('data/dolomites.json');
  if (real) return { net: SkiNetwork.fromJSON(real), demo: false };
  const demo = await fetchJSON('data/demo.json');
  if (!demo) throw new Error('The ski data could not be loaded. Check your connection and reload.');
  return { net: SkiNetwork.fromJSON(demo), demo: true };
}

export function App() {
  const [load, setLoad] = useState<Load>({ status: 'loading' });
  useEffect(() => {
    loadNetwork()
      .then(({ net, demo }) => setLoad({ status: 'ready', net, demo }))
      .catch((err: unknown) => setLoad({ status: 'error', message: err instanceof Error ? err.message : String(err) }));
  }, []);

  if (load.status === 'ready') return <PlannerScreen net={load.net} demo={load.demo} />;
  return (
    <main className="loading">
      <h1>Dolo Routes</h1>
      <p role="status">{load.status === 'loading' ? 'Loading the Dolomites ski map…' : load.message}</p>
    </main>
  );
}

type Open = 'search' | 'save' | 'saved' | 'share' | 'about' | null;
const NO_COORDS: [number, number][] = [];

function PlannerScreen({ net, demo }: { net: SkiNetwork; demo: boolean }) {
  const [initialLink] = useState<RouteLink | null>(() => linkFromHash(window.location.hash));
  const planner = usePlanner(net, initialLink);
  const saved = useSavedRoutes();
  const isDesktop = useIsDesktop();
  const [selected, setSelected] = useState<string | null>(null);
  const [selectedPlaceId, setSelectedPlaceId] = useState<string | null>(null);
  const [open, setOpen] = useState<Open>(null);
  const [expanded, setExpanded] = useState(false);
  const [locating, setLocating] = useState(false);
  const [toast, setToast] = useState<string | null>(null);
  const [focus, setFocus] = useState<FocusRequest | null>(null);
  const focusId = useRef(0);
  const newerData = useNewerSkiData(net.dataVersion);
  // The step picked in the step list, highlighted on the map until the route changes or the map is tapped.
  const [picked, setPicked] = useState<{ route: PlannedRoute; stepId: number } | null>(null);
  const [updateDismissed, setUpdateDismissed] = useState(false);

  const say = useCallback((message: string) => setToast(message), []);
  useEffect(() => {
    if (!toast) return;
    const t = setTimeout(() => setToast(null), 2800);
    return () => clearTimeout(t);
  }, [toast]);

  const focusOn = useCallback((bbox: [number, number, number, number] | null) => {
    if (bbox) setFocus({ id: ++focusId.current, bbox });
  }, []);

  // A route link in the address: show it once the map is up.
  useEffect(() => {
    if (!initialLink) return;
    say(initialLink.d && initialLink.d !== net.dataVersion ? 'Route opened. It was made with older ski data.' : 'Route opened from link');
    // routeBBox is ready on first render because the planner starts from the link.
    focusOn(planner.routeBBox);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // "/" opens search, like most map apps.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const typing = e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement;
      if (e.key === '/' && !typing && !open) {
        e.preventDefault();
        setOpen('search');
      }
    };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [open]);

  const padding = useMemo(
    () =>
      isDesktop
        ? { top: 80, bottom: 60, left: 60, right: 70 }
        : { top: 90, bottom: Math.round(window.innerHeight * 0.4) + 20, left: 30, right: 30 },
    [isDesktop],
  );

  const selectedEdge = selected ? net.edge(selected) : undefined;
  const selectedPlace = selectedPlaceId ? net.place(selectedPlaceId) : undefined;
  const avoided = planner.prefs.avoidedEdgeIDs;

  const act = (fn: () => void) => {
    fn();
    setSelected(null);
    setSelectedPlaceId(null);
  };
  const selectEdge = (id: string | null) => {
    setSelected(id);
    setSelectedPlaceId(null);
  };
  const selectPlace = (p: Place) => {
    setSelectedPlaceId(p.id);
    setSelected(null);
    setPicked(null);
  };
  const focusPlace = (p: Place) => {
    const at = net.nodes.get(p.node) ?? [p.lon, p.lat];
    const lons = [p.lon, at[0]];
    const lats = [p.lat, at[1]];
    // At least ~1.5 km across, so the hut or village is shown with the lifts around it.
    focusOn([Math.min(...lons) - 0.01, Math.min(...lats) - 0.006, Math.max(...lons) + 0.01, Math.max(...lats) + 0.006]);
  };

  const locate = () => {
    if (!navigator.geolocation) return say('Location is not available in this browser.');
    setLocating(true);
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        setLocating(false);
        const nearest = net.nearestNode([pos.coords.longitude, pos.coords.latitude], 500);
        if (!nearest) return say("You're not near a lift or run on this map.");
        planner.setWaypoints((w) => [{ node: nearest.id }, ...w.slice(1)]);
        const c = net.nodes.get(nearest.id)!;
        focusOn([c[0] - 0.01, c[1] - 0.007, c[0] + 0.01, c[1] + 0.007]);
      },
      (err) => {
        setLocating(false);
        say(err.code === err.PERMISSION_DENIED ? 'Location permission is off for this site.' : "Couldn't get your location.");
      },
      { enableHighAccuracy: true, timeout: 10000 },
    );
  };

  const highlightedStep = picked && picked.route === planner.route ? planner.route.steps[picked.stepId] ?? null : null;
  const focusStep = (s: RouteStep) => {
    if (planner.route) setPicked({ route: planner.route, stepId: s.id });
    selectEdge(null); // one highlight at a time
    if (!isDesktop) setExpanded(false); // on phones, make room so the highlighted lift or run is visible
    focusOn(bboxOf(s.geometry));
  };

  return (
    <div className="app">
      <Panel
        net={net}
        planner={planner}
        demo={demo}
        expanded={expanded}
        onToggleExpanded={() => setExpanded((x) => !x)}
        onFocusStep={focusStep}
        highlightedStepId={highlightedStep?.id ?? null}
        onLocate={locate}
        locating={locating}
        onSave={() => setOpen('save')}
        onShare={() => setOpen('share')}
        onOpenSaved={() => setOpen('saved')}
        onOpenAbout={() => setOpen('about')}
        onLoadTour={(tour) => {
          planner.loadTour(tour);
          selectEdge(null);
          const coords = tour.waypoints.map((w) => ('edge' in w ? net.edge(w.edge)?.geometry[0] : net.nodes.get(w.node)));
          focusOn(bboxOf(coords.filter((c): c is [number, number] => Boolean(c))));
        }}
      />
      <main className="map-area">
        <SkiMap
          network={net}
          route={planner.routeCoords}
          highlight={highlightedStep?.geometry ?? NO_COORDS}
          stops={planner.stopCoords}
          selectedEdgeId={selected}
          selectedPlaceId={selectedPlaceId}
          avoidedEdgeIds={avoided}
          showBuses={planner.prefs.useSkiBuses === true}
          focus={focus}
          padding={padding}
          onSelectEdge={(id) => {
            selectEdge(id);
            setPicked(null);
          }}
          onSelectPlace={(id) => {
            const p = net.place(id);
            if (p) selectPlace(p);
          }}
          onClearSelection={() => {
            selectEdge(null);
            setPicked(null);
          }}
        />
        <div className="map-top">
          <button type="button" className="search-pill" onClick={() => setOpen('search')} aria-label="Find a lift, run or place">
            <IconSearch />
            <span>Find a lift, run or place</span>
            <kbd aria-hidden="true">/</kbd>
          </button>
          <button type="button" className="icon-btn mobile-only" aria-label="Saved routes" onClick={() => setOpen('saved')}>
            <IconBookmark />
          </button>
          <button type="button" className="icon-btn mobile-only" aria-label="About, data and safety" onClick={() => setOpen('about')}>
            <IconInfo />
          </button>
        </div>
        {newerData && !updateDismissed && <UpdateBanner onDismiss={() => setUpdateDismissed(true)} />}
        {selectedEdge && (
          <FeatureCard
            edge={selectedEdge}
            hasStops={planner.waypoints.length > 0}
            avoided={avoided.includes(selectedEdge.id)}
            onStart={() => act(() => planner.setWaypoints((w) => [{ edge: selectedEdge.id }, ...w.slice(1)]))}
            onAddStop={() => act(() => planner.setWaypoints((w) => [...w, { edge: selectedEdge.id }]))}
            onToggleAvoid={() =>
              planner.setPrefs((p) => ({
                ...p,
                avoidedEdgeIDs: p.avoidedEdgeIDs.includes(selectedEdge.id)
                  ? p.avoidedEdgeIDs.filter((x) => x !== selectedEdge.id)
                  : [...p.avoidedEdgeIDs, selectedEdge.id],
              }))
            }
            onClose={() => setSelected(null)}
          />
        )}
        {selectedPlace && (
          <PlaceCard
            net={net}
            place={selectedPlace}
            hasStops={planner.waypoints.length > 0}
            onStart={() => act(() => planner.setWaypoints((w) => [{ node: selectedPlace.node }, ...w.slice(1)]))}
            onAddStop={() => act(() => planner.setWaypoints((w) => [...w, { node: selectedPlace.node }]))}
            onClose={() => setSelectedPlaceId(null)}
          />
        )}
      </main>

      {open === 'search' && (
        <SearchDialog
          net={net}
          onClose={() => setOpen(null)}
          onPick={(r) => {
            setOpen(null);
            if (isPlaceResult(r)) {
              selectPlace(r.place);
              focusPlace(r.place);
              return;
            }
            selectEdge(r.primaryEdgeID);
            focusOn(bboxOf(r.edgeIDs.flatMap((id) => net.edge(id)?.geometry ?? [])));
          }}
        />
      )}
      {open === 'save' && planner.route && (
        <SaveDialog
          initialName={planner.name}
          updating={Boolean(planner.savedId)}
          onClose={() => setOpen(null)}
          onSave={(name) => {
            const route = planner.route!;
            const id = planner.savedId ?? crypto.randomUUID();
            const ok = saved.save({
              id,
              name,
              link: { v: 1, n: name, w: planner.waypoints, p: planner.prefs, d: net.dataVersion },
              totalSeconds: route.totalSeconds,
              lifts: route.steps.filter((s) => s.kind === 'lift').length,
              skiM: route.steps.filter((s) => s.kind === 'run').reduce((a, s) => a + s.lengthM, 0),
            });
            planner.setName(name);
            planner.setSavedId(id);
            setOpen(null);
            say(ok ? `Saved “${name}”` : 'This browser is out of storage space for saved routes.');
          }}
        />
      )}
      {open === 'saved' && (
        <SavedDialog
          routes={saved.routes}
          currentData={net.dataVersion}
          onClose={() => setOpen(null)}
          onDelete={(r) => {
            saved.remove(r.id);
            if (planner.savedId === r.id) planner.setSavedId(null);
            say(`Deleted “${r.name}”`);
          }}
          onOpen={(r) => {
            planner.load(r.link, r.id);
            setOpen(null);
            selectEdge(null);
            const coords = r.link.w.map((w) => ('edge' in w ? net.edge(w.edge)?.geometry[0] : net.nodes.get(w.node)));
            focusOn(bboxOf(coords.filter((c): c is [number, number] => Boolean(c))));
          }}
        />
      )}
      {open === 'share' && planner.route && (
        <ShareDialog name={planner.name} route={planner.route} encoded={planner.encodedLink} onCopied={say} onClose={() => setOpen(null)} />
      )}
      {open === 'about' && <AboutDialog net={net} onClose={() => setOpen(null)} />}
      <Toast message={toast} />
      {selectedEdge && <span className="visually-hidden" aria-live="polite">Selected {displayName(selectedEdge)}</span>}
      {selectedPlace && <span className="visually-hidden" aria-live="polite">Selected {selectedPlace.name}</span>}
    </div>
  );
}
