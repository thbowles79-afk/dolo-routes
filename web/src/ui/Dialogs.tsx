import { useMemo, useState } from 'react';
import { formatDistance, formatDuration } from '../core/format';
import { isPlaceResult, type SearchResult, type SkiNetwork } from '../core/network';
import { appURL } from '../core/routeLink';
import { shareText } from '../core/steps';
import type { PlannedRoute } from '../core/types';
import type { SavedRoute } from '../state';
import { Dialog, Plate } from './Common';
import { IconClose } from './Icons';

export function SearchDialog({ net, onPick, onClose }: { net: SkiNetwork; onPick: (r: SearchResult) => void; onClose: () => void }) {
  const [query, setQuery] = useState('');
  const results = useMemo(() => net.search(query), [net, query]);
  return (
    <Dialog title="Find a lift, run or place" onClose={onClose}>
      <label className="visually-hidden" htmlFor="search-input">
        Lift, run, village, pass or hut
      </label>
      <input
        id="search-input"
        className="field"
        data-autofocus
        type="search"
        autoComplete="off"
        placeholder="Saslong, Passo Sella, Corvara…"
        value={query}
        onChange={(e) => setQuery(e.target.value)}
        onKeyDown={(e) => {
          if (e.key === 'Enter' && results[0]) onPick(results[0]);
        }}
      />
      {query.trim() && results.length === 0 && (
        <p className="hint" style={{ marginTop: 12 }}>
          Nothing called “{query.trim()}”. Try part of the name, or the lift or run number.
        </p>
      )}
      <ul className="results">
        {results.map((r) => (
          <li key={r.key}>
            <button type="button" className="result" onClick={() => onPick(r)}>
              {isPlaceResult(r) ? (
                <Plate kind={r.kind} />
              ) : (
                <Plate kind={r.kind === 'lift' ? 'lift' : 'run'} difficulty={r.difficulty} />
              )}
              <span>
                <span className="result-title">{r.title}</span>
                <span className="result-sub">{r.subtitle}</span>
              </span>
            </button>
          </li>
        ))}
      </ul>
    </Dialog>
  );
}

export function SaveDialog({ initialName, updating, onSave, onClose }: {
  initialName: string;
  updating: boolean;
  onSave: (name: string) => void;
  onClose: () => void;
}) {
  const [name, setName] = useState(initialName);
  return (
    <Dialog title={updating ? 'Update saved route' : 'Save route'} onClose={onClose}>
      <form
        onSubmit={(e) => {
          e.preventDefault();
          onSave(name.trim() || initialName);
        }}
      >
        <p>Saved routes stay in this browser and work without signal.</p>
        <label className="visually-hidden" htmlFor="route-name">
          Route name
        </label>
        <input id="route-name" className="field" data-autofocus value={name} maxLength={80} onChange={(e) => setName(e.target.value)} />
        <div className="btn-row" style={{ marginTop: 14, justifyContent: 'flex-end' }}>
          <button type="button" className="btn" onClick={onClose}>
            Cancel
          </button>
          <button type="submit" className="btn btn-primary">
            {updating ? 'Update' : 'Save'}
          </button>
        </div>
      </form>
    </Dialog>
  );
}

export function SavedDialog({ routes, currentData, onOpen, onDelete, onClose }: {
  routes: SavedRoute[];
  currentData: string;
  onOpen: (r: SavedRoute) => void;
  onDelete: (r: SavedRoute) => void;
  onClose: () => void;
}) {
  return (
    <Dialog title="Saved routes" onClose={onClose}>
      {routes.length === 0 ? (
        <p className="hint">No saved routes yet. Plan one on the map and choose Save.</p>
      ) : (
        <ul className="saved">
          {routes.map((r) => (
            <li key={r.id}>
              <button type="button" className="result" style={{ gridTemplateColumns: '1fr' }} onClick={() => onOpen(r)}>
                <span>
                  <span className="result-title">{r.name}</span>
                  <span className="result-sub">
                    {formatDuration(r.totalSeconds)}, {r.lifts} {r.lifts === 1 ? 'lift' : 'lifts'}, {formatDistance(r.skiM)} skiing
                    {r.link.d && r.link.d !== currentData ? '. Made with older ski data' : ''}
                  </span>
                </span>
              </button>
              <button type="button" className="icon-btn" aria-label={`Delete ${r.name}`} onClick={() => onDelete(r)}>
                <IconClose />
              </button>
            </li>
          ))}
        </ul>
      )}
    </Dialog>
  );
}

export function ShareDialog({ name, route, encoded, onCopied, onClose }: {
  name: string;
  route: PlannedRoute;
  encoded: string;
  onCopied: (what: string) => void;
  onClose: () => void;
}) {
  const url = `${window.location.origin}${window.location.pathname}#r=${encoded}`;
  const isApple = /iPhone|iPad|iPod/.test(navigator.userAgent);
  const copy = async (text: string, what: string) => {
    try {
      await navigator.clipboard.writeText(text);
      onCopied(`${what} copied`);
    } catch {
      onCopied('Copying is blocked here. Select the link and copy it by hand.');
    }
  };
  return (
    <Dialog title={`Share “${name}”`} onClose={onClose}>
      <p>Anyone with the link sees this route in their browser. With the iPhone app installed, they can open it there and follow it.</p>
      <div className="link-box">
        <label className="visually-hidden" htmlFor="share-url">
          Route link
        </label>
        <input id="share-url" className="field" readOnly value={url} onFocus={(e) => e.target.select()} />
        <button type="button" className="btn btn-primary" data-autofocus onClick={() => copy(url, 'Link')}>
          Copy link
        </button>
      </div>
      <div className="btn-row">
        {typeof navigator.share === 'function' && (
          <button
            type="button"
            className="btn"
            onClick={() => navigator.share({ title: name, text: `${name}, ${formatDuration(route.totalSeconds)}`, url }).catch(() => {})}
          >
            Send…
          </button>
        )}
        <a className="btn" href={appURL(encoded)} title={isApple ? undefined : 'Works on an iPhone with Dolo Routes installed'}>
          Open in the iPhone app
        </a>
        <button type="button" className="btn" onClick={() => copy(shareText(name, route.steps, route.totalSeconds), 'Step list')}>
          Copy step list
        </button>
      </div>
    </Dialog>
  );
}

export function AboutDialog({ net, onClose }: { net: SkiNetwork; onClose: () => void }) {
  const built = net.generatedAt ? new Date(net.generatedAt).toLocaleDateString(undefined, { dateStyle: 'medium' }) : 'unknown';
  return (
    <Dialog title="About Dolo Routes" onClose={onClose}>
      <p>
        <strong>Check before you go.</strong> The planner doesn't know which lifts and runs are open today, or about
        closures, avalanche danger and weather. Follow signage and the ski patrol, and plan within your ability.
      </p>
      <p>Times are estimates for average conditions, including typical lift queues.</p>
      <p>
        Works offline: once loaded, the planner, the ski network and your saved routes stay available. On iPhone, use
        Share › Add to Home Screen. Map areas you've looked at are kept for offline use too.
      </p>
      <p>
        Piste and lift data © <a href="https://www.openstreetmap.org/copyright">OpenStreetMap contributors</a> (ODbL),
        updated {built}. Map tiles by OpenFreeMap and OpenMapTiles. Map rendering by MapLibre. Not affiliated with
        Dolomiti Superski or any lift operator.
      </p>
    </Dialog>
  );
}
