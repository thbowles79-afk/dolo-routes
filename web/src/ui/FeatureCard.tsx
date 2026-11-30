import { formatDistance, formatDuration } from '../core/format';
import { capitalize, colorName, displayName, liftTypeName, placeSubtitle, type SkiNetwork } from '../core/network';
import type { Place, SkiEdge } from '../core/types';
import { Plate } from './Common';
import { IconClose } from './Icons';

interface Props {
  edge: SkiEdge;
  hasStops: boolean;
  avoided: boolean;
  onStart: () => void;
  onAddStop: () => void;
  onToggleAvoid: () => void;
  onClose: () => void;
}

export function FeatureCard({ edge, hasStops, avoided, onStart, onAddStop, onToggleAvoid, onClose }: Props) {
  const parts: string[] = [];
  if (edge.kind === 'lift') {
    parts.push(liftTypeName(edge.liftType));
    if (edge.durationS) parts.push(`${formatDuration(edge.durationS)} ride`);
  } else {
    parts.push(edge.difficulty ? capitalize(colorName(edge.difficulty)) : 'Unmarked');
  }
  parts.push(formatDistance(edge.lengthM));
  if (edge.area) parts.push(edge.area);

  return (
    <div className="feature-card" role="region" aria-label={`Selected: ${displayName(edge)}`}>
      <div className="feature-head">
        <Plate kind={edge.kind === 'lift' ? 'lift' : 'run'} difficulty={edge.difficulty} />
        <div>
          <p className="feature-title">{displayName(edge)}</p>
          <p className="feature-sub">{parts.join(', ')}</p>
        </div>
        <button type="button" className="icon-btn" aria-label="Close" onClick={onClose}>
          <IconClose />
        </button>
      </div>
      <div className="btn-row">
        {hasStops ? (
          <>
            <button type="button" className="btn btn-primary" onClick={onAddStop}>
              Add stop
            </button>
            <button type="button" className="btn" onClick={onStart}>
              Start here
            </button>
          </>
        ) : (
          <button type="button" className="btn btn-primary" onClick={onStart}>
            Start here
          </button>
        )}
        <button type="button" className="btn btn-avoid" aria-pressed={avoided} onClick={onToggleAvoid} style={{ marginLeft: 'auto' }}>
          {avoided ? 'Avoided' : 'Avoid'}
        </button>
      </div>
    </div>
  );
}

interface PlaceProps {
  net: SkiNetwork;
  place: Place;
  hasStops: boolean;
  onStart: () => void;
  onAddStop: () => void;
  onClose: () => void;
}

/** A village, pass or hut picked in search or on the map. Routes go to where it is reached (see placeSubtitle). */
export function PlaceCard({ net, place, hasStops, onStart, onAddStop, onClose }: PlaceProps) {
  return (
    <div className="feature-card" role="region" aria-label={`Selected: ${place.name}`}>
      <div className="feature-head">
        <Plate kind={place.kind} />
        <div>
          <p className="feature-title">{place.name}</p>
          <p className="feature-sub">{placeSubtitle(net, place)}</p>
        </div>
        <button type="button" className="icon-btn" aria-label="Close" onClick={onClose}>
          <IconClose />
        </button>
      </div>
      <div className="btn-row">
        {hasStops ? (
          <>
            <button type="button" className="btn btn-primary" onClick={onAddStop}>
              Add stop
            </button>
            <button type="button" className="btn" onClick={onStart}>
              Start here
            </button>
          </>
        ) : (
          <button type="button" className="btn btn-primary" onClick={onStart}>
            Start here
          </button>
        )}
      </div>
    </div>
  );
}
