import type {
  ExpressionSpecification,
  FilterSpecification,
  StyleSpecification,
} from '@maplibre/maplibre-gl-style-spec';
import {
  AttributionControl,
  GeolocateControl,
  Map as MapLibreMap,
  NavigationControl,
  setWorkerUrl,
  type GeoJSONSource,
  type MapMouseEvent,
} from 'maplibre-gl';
import workerUrl from 'maplibre-gl/dist/maplibre-gl-worker.mjs?url';
import { useEffect, useRef, useState } from 'react';
import { project } from '../core/geo';
import type { SkiNetwork } from '../core/network';
import type { LonLat } from '../core/types';

setWorkerUrl(workerUrl);

/** Free OpenStreetMap vector tiles, no key. Override with VITE_MAP_STYLE_URL. */
export const STYLE_URL: string = import.meta.env.VITE_MAP_STYLE_URL ?? 'https://tiles.openfreemap.org/styles/liberty';
const LABEL_FONT = ['Noto Sans Regular'];
const NUMBER_FONT = ['Noto Sans Bold'];

const C = {
  green: '#21a04c',
  blue: '#1b6bdb',
  red: '#db2626',
  black: '#15161a',
  orange: '#f28c1a',
  unknown: '#8c949f',
  lift: '#2e3440',
  route: '#7b2fe3',
  select: '#ffc800',
  bus: '#0f7a74',
  place: '#7a4a24',
};

const RUN_LAYERS = ['dolo-runs', 'dolo-runs-freeride'];
const TAPPABLE = [...RUN_LAYERS, 'dolo-runs-casing', 'dolo-lifts', 'dolo-lifts-casing'];
const PLACE_LAYERS = ['dolo-places', 'dolo-place-labels'];
const PLACES_MIN_ZOOM = 11.5;

export interface FocusRequest {
  id: number;
  bbox: [number, number, number, number];
}

interface Props {
  network: SkiNetwork;
  route: LonLat[];
  /** The route step picked in the step list, drawn with a highlight on top of the route. */
  highlight: LonLat[];
  stops: LonLat[];
  selectedEdgeId: string | null;
  /** A village, pass or hut picked in search or on the map: ringed in yellow. */
  selectedPlaceId: string | null;
  avoidedEdgeIds: string[];
  /** Draw the ski bus lines (only while "Use ski buses" is on). */
  showBuses: boolean;
  focus: FocusRequest | null;
  padding: { top: number; bottom: number; left: number; right: number };
  onSelectEdge: (id: string) => void;
  onSelectPlace: (id: string) => void;
  onClearSelection: () => void;
}

/** Offline or blocked tiles: a plain background still shows pistes, lifts and the route. */
const FALLBACK_STYLE: StyleSpecification = {
  version: 8,
  sources: {},
  layers: [{ id: 'background', type: 'background', paint: { 'background-color': '#e8edf2' } }],
};

async function loadStyle(url: string): Promise<StyleSpecification> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8000);
  try {
    const res = await fetch(url, { signal: controller.signal });
    if (!res.ok) throw new Error(String(res.status));
    return (await res.json()) as StyleSpecification;
  } catch {
    return FALLBACK_STYLE;
  } finally {
    clearTimeout(timer);
  }
}

function networkGeoJSON(net: SkiNetwork): GeoJSON.FeatureCollection {
  return {
    type: 'FeatureCollection',
    features: net.edges
      .filter((e) => e.kind !== 'link' && !e.descent) // a gondola's way down shares its line
      .map((e) => ({
        type: 'Feature',
        properties: {
          id: e.id,
          kind: e.kind,
          difficulty: e.difficulty ?? 'unknown',
          label: e.name || e.ref || '',
        },
        geometry: { type: 'LineString', coordinates: e.geometry },
      })),
  };
}

/** Huts and passes as points (villages are on the base map already), plus the selected place of any kind. */
function placesGeoJSON(net: SkiNetwork): GeoJSON.FeatureCollection {
  return {
    type: 'FeatureCollection',
    features: net.places.map((p) => ({
      type: 'Feature',
      properties: { id: p.id, kind: p.kind, label: p.name },
      geometry: { type: 'Point', coordinates: [p.lon, p.lat] },
    })),
  };
}

const emptyLine = (coords: LonLat[]): GeoJSON.FeatureCollection => ({
  type: 'FeatureCollection',
  features: coords.length >= 2 ? [{ type: 'Feature', properties: {}, geometry: { type: 'LineString', coordinates: coords } }] : [],
});

const stopPoints = (coords: LonLat[]): GeoJSON.FeatureCollection => ({
  type: 'FeatureCollection',
  features: coords.map((c, i) => ({ type: 'Feature', properties: { label: String(i + 1) }, geometry: { type: 'Point', coordinates: c } })),
});

const width = (z10: number, z15: number): ExpressionSpecification => ['interpolate', ['linear'], ['zoom'], 10, z10, 15, z15];
const idFilter = (id: string | null): FilterSpecification => ['==', ['get', 'id'], id ?? '__none__'];
const idsFilter = (ids: string[]): FilterSpecification => ['in', ['get', 'id'], ['literal', ids.length ? ids : ['__none__']]];

function installLayers(map: MapLibreMap, net: SkiNetwork, hasGlyphs: boolean) {
  map.addSource('dolo-network', { type: 'geojson', data: networkGeoJSON(net) });
  map.addSource('dolo-route', { type: 'geojson', data: emptyLine([]) });
  map.addSource('dolo-step', { type: 'geojson', data: emptyLine([]) });
  map.addSource('dolo-stops', { type: 'geojson', data: stopPoints([]) });
  map.addSource('dolo-places', { type: 'geojson', data: placesGeoJSON(net) });

  const isRun: FilterSpecification = ['==', ['get', 'kind'], 'run'];
  const isLift: FilterSpecification = ['==', ['get', 'kind'], 'lift'];
  const round = { 'line-cap': 'round', 'line-join': 'round' } as const;

  map.addLayer({
    id: 'dolo-selected', type: 'line', source: 'dolo-network', filter: idFilter(null), layout: round,
    paint: { 'line-color': C.select, 'line-width': width(9, 14), 'line-opacity': 0.85 },
  });
  map.addLayer({
    id: 'dolo-runs-casing', type: 'line', source: 'dolo-network', filter: isRun, layout: round,
    paint: { 'line-color': '#ffffff', 'line-width': width(3, 7), 'line-opacity': 0.9 },
  });
  map.addLayer({
    id: 'dolo-runs', type: 'line', source: 'dolo-network', layout: round,
    filter: ['all', isRun, ['!=', ['get', 'difficulty'], 'freeride']],
    paint: {
      'line-width': width(1.6, 4),
      'line-color': ['match', ['get', 'difficulty'],
        'novice', C.green, 'easy', C.blue, 'intermediate', C.red, 'advanced', C.black, 'expert', C.black, C.unknown],
    },
  });
  map.addLayer({
    id: 'dolo-runs-freeride', type: 'line', source: 'dolo-network', layout: round,
    filter: ['all', isRun, ['==', ['get', 'difficulty'], 'freeride']],
    paint: { 'line-width': width(1.6, 4), 'line-color': C.orange, 'line-dasharray': [2, 1.5] },
  });
  map.addLayer({
    id: 'dolo-lifts-casing', type: 'line', source: 'dolo-network', filter: isLift,
    paint: { 'line-color': '#ffffff', 'line-width': width(2.6, 5), 'line-opacity': 0.9 },
  });
  map.addLayer({
    id: 'dolo-lifts', type: 'line', source: 'dolo-network', filter: isLift,
    paint: { 'line-color': C.lift, 'line-width': width(1.2, 2.4) },
  });
  map.addLayer({
    id: 'dolo-buses', type: 'line', source: 'dolo-network', filter: ['==', ['get', 'kind'], 'bus'],
    layout: { ...round, visibility: 'none' },
    paint: { 'line-color': C.bus, 'line-width': width(2, 3.5), 'line-dasharray': [1.6, 1.6], 'line-opacity': 0.9 },
  });
  map.addLayer({
    id: 'dolo-avoided', type: 'line', source: 'dolo-network', filter: idsFilter([]),
    paint: { 'line-color': C.red, 'line-width': width(2, 3), 'line-dasharray': [1, 1.2] },
  });
  map.addLayer({
    id: 'dolo-route-casing', type: 'line', source: 'dolo-route', layout: round,
    paint: { 'line-color': '#ffffff', 'line-width': width(7, 11) },
  });
  // Same yellow as a tapped lift or run, wider than the route's white casing so it rings the purple line.
  map.addLayer({
    id: 'dolo-step-glow', type: 'line', source: 'dolo-step', layout: round,
    paint: { 'line-color': C.select, 'line-width': width(13, 19) },
  });
  map.addLayer({
    id: 'dolo-route', type: 'line', source: 'dolo-route', layout: round,
    paint: { 'line-color': C.route, 'line-width': width(4, 6.5) },
  });
  if (hasGlyphs) {
    map.addLayer({
      id: 'dolo-labels', type: 'symbol', source: 'dolo-network', minzoom: 12.5,
      filter: ['all', ['!=', ['get', 'label'], ''], ['!=', ['get', 'kind'], 'bus']],
      layout: { 'text-field': ['get', 'label'], 'symbol-placement': 'line', 'text-font': LABEL_FONT, 'text-size': 12 },
      paint: { 'text-color': '#1c2433', 'text-halo-color': '#ffffff', 'text-halo-width': 1.5 },
    });
  }
  // Huts and passes: small brown dots from zoom 11.5, named from 13. The selected place (any kind) gets a yellow ring.
  const notVillage: FilterSpecification = ['!=', ['get', 'kind'], 'village'];
  map.addLayer({
    id: 'dolo-place-selected', type: 'circle', source: 'dolo-places', filter: idFilter(null),
    paint: { 'circle-radius': 11, 'circle-color': C.select, 'circle-opacity': 0.9 },
  });
  map.addLayer({
    id: 'dolo-places', type: 'circle', source: 'dolo-places', minzoom: PLACES_MIN_ZOOM, filter: notVillage,
    paint: {
      'circle-radius': ['interpolate', ['linear'], ['zoom'], PLACES_MIN_ZOOM, 3.5, 15, 6.5],
      'circle-color': C.place,
      'circle-stroke-color': '#ffffff',
      'circle-stroke-width': 1.5,
    },
  });
  if (hasGlyphs) {
    map.addLayer({
      id: 'dolo-place-labels', type: 'symbol', source: 'dolo-places', minzoom: 13, filter: notVillage,
      layout: {
        'text-field': ['get', 'label'], 'text-font': LABEL_FONT, 'text-size': 11.5,
        'text-anchor': 'top', 'text-offset': [0, 0.7], 'text-optional': true,
      },
      paint: { 'text-color': C.place, 'text-halo-color': '#ffffff', 'text-halo-width': 1.5 },
    });
  }
  map.addLayer({
    id: 'dolo-stops', type: 'circle', source: 'dolo-stops',
    paint: { 'circle-radius': 11, 'circle-color': C.route, 'circle-stroke-color': '#ffffff', 'circle-stroke-width': 2 },
  });
  if (hasGlyphs) {
    map.addLayer({
      id: 'dolo-stop-numbers', type: 'symbol', source: 'dolo-stops',
      layout: { 'text-field': ['get', 'label'], 'text-font': NUMBER_FONT, 'text-size': 12, 'text-allow-overlap': true, 'icon-allow-overlap': true },
      paint: { 'text-color': '#ffffff' },
    });
  }
}

export function SkiMap(props: Props) {
  const container = useRef<HTMLDivElement>(null);
  const mapRef = useRef<MapLibreMap | null>(null);
  const propsRef = useRef(props);
  propsRef.current = props;
  const [ready, setReady] = useState(false);
  const [failed, setFailed] = useState<string | null>(null);
  const { network } = props;

  useEffect(() => {
    let cancelled = false;
    let map: MapLibreMap | null = null;
    void loadStyle(STYLE_URL).then((style) => {
      if (cancelled || !container.current) return;
      try {
        map = new MapLibreMap({
          container: container.current,
          style,
          bounds: network.bbox,
          fitBoundsOptions: { padding: 40 },
          minZoom: 7,
          maxZoom: 18,
          maxPitch: 0,
          attributionControl: false,
        });
      } catch (err) {
        setFailed(err instanceof Error ? err.message : String(err));
        return;
      }
      mapRef.current = map;
      (window as unknown as { __dolo?: { map: MapLibreMap } }).__dolo = { map };
      map.addControl(new AttributionControl({ compact: true, customAttribution: 'Pistes & lifts © OpenStreetMap contributors' }), 'bottom-right');
      map.addControl(new NavigationControl({ showCompass: true }), 'top-right');
      map.addControl(
        new GeolocateControl({ positionOptions: { enableHighAccuracy: true }, trackUserLocation: true }),
        'top-right',
      );
      const m = map;
      m.on('load', () => {
        installLayers(m, network, Boolean(style.glyphs));
        setReady(true);
      });
      m.on('click', (e: MapMouseEvent) => {
        const p = e.point;
        // A hut or pass under the finger wins over the run it sits on.
        const placeLayers = PLACE_LAYERS.filter((id) => m.getLayer(id));
        const place = m.queryRenderedFeatures([[p.x - 10, p.y - 10], [p.x + 10, p.y + 10]], { layers: placeLayers })[0];
        const placeId = place?.properties?.id as string | undefined;
        if (placeId) return propsRef.current.onSelectPlace(placeId);
        const layers = TAPPABLE.filter((id) => m.getLayer(id));
        const features = m.queryRenderedFeatures([[p.x - 14, p.y - 14], [p.x + 14, p.y + 14]], { layers });
        const here: LonLat = [e.lngLat.lng, e.lngLat.lat];
        let best: { id: string; d: number } | null = null;
        for (const f of features) {
          const id = f.properties?.id as string | undefined;
          const edge = id ? propsRef.current.network.edge(id) : undefined;
          const proj = edge ? project(here, edge.geometry) : null;
          if (id && proj && (!best || proj.distance < best.d)) best = { id, d: proj.distance };
        }
        if (best) propsRef.current.onSelectEdge(best.id);
        else propsRef.current.onClearSelection();
      });
      for (const id of [...TAPPABLE, ...PLACE_LAYERS]) {
        m.on('mouseenter', id, () => (m.getCanvas().style.cursor = 'pointer'));
        m.on('mouseleave', id, () => (m.getCanvas().style.cursor = ''));
      }
    });
    return () => {
      cancelled = true;
      map?.remove();
      mapRef.current = null;
      setReady(false);
    };
  }, [network]);

  const { route, highlight, stops, selectedEdgeId, selectedPlaceId, avoidedEdgeIds, showBuses, focus, padding } = props;

  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map) return;
    (map.getSource('dolo-route') as GeoJSONSource | undefined)?.setData(emptyLine(route));
  }, [ready, route]);

  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map) return;
    (map.getSource('dolo-step') as GeoJSONSource | undefined)?.setData(emptyLine(highlight));
  }, [ready, highlight]);

  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map) return;
    (map.getSource('dolo-stops') as GeoJSONSource | undefined)?.setData(stopPoints(stops));
  }, [ready, stops]);

  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map) return;
    map.setFilter('dolo-selected', idFilter(selectedEdgeId));
  }, [ready, selectedEdgeId]);

  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map) return;
    map.setFilter('dolo-place-selected', idFilter(selectedPlaceId));
  }, [ready, selectedPlaceId]);

  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map) return;
    map.setFilter('dolo-avoided', idsFilter(avoidedEdgeIds));
  }, [ready, avoidedEdgeIds]);

  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map) return;
    map.setLayoutProperty('dolo-buses', 'visibility', showBuses ? 'visible' : 'none');
  }, [ready, showBuses]);

  const lastFocus = useRef<number | null>(null);
  useEffect(() => {
    const map = mapRef.current;
    if (!ready || !map || !focus || focus.id === lastFocus.current) return;
    lastFocus.current = focus.id;
    const [w, s, e, n] = focus.bbox;
    map.fitBounds([[w, s], [e, n]], { padding, maxZoom: 15, duration: 700 });
  }, [ready, focus, padding]);

  return (
    <>
      <div ref={container} className="map" role="region" aria-label="Ski map: tap a lift, run or hut to select it" />
      {failed && (
        <div className="map-fallback">
          <p>
            This browser can't draw the map ({failed}). You can still search for lifts, runs and places and plan a route.
          </p>
        </div>
      )}
    </>
  );
}
