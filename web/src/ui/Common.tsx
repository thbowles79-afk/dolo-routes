import { useEffect, useId, useRef, type ReactNode } from 'react';
import type { Difficulty, StepKind } from '../core/types';
import { IconBus, IconClose, IconLift, IconSki, IconWalk } from './Icons';

/** Trail-sign plate: piste color for runs, slate for lifts, teal for ski buses, outlined for walks. */
export function Plate({ kind, difficulty, number }: { kind: StepKind; difficulty?: Difficulty | undefined; number?: number }) {
  const cls = kind === 'run' ? `plate plate-${difficulty ?? 'unknown'}` : `plate plate-${kind}`;
  const Icon = kind === 'lift' ? IconLift : kind === 'run' ? IconSki : kind === 'bus' ? IconBus : IconWalk;
  return (
    <span className={cls} aria-hidden="true">
      <Icon />
      {number !== undefined && <span>{number}</span>}
    </span>
  );
}

export function Dialog({ title, onClose, children }: { title: string; onClose: () => void; children: ReactNode }) {
  const ref = useRef<HTMLDivElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  const titleId = useId();

  useEffect(() => {
    const previous = document.activeElement as HTMLElement | null;
    const first = ref.current?.querySelector<HTMLElement>('[data-autofocus]') ?? ref.current?.querySelector<HTMLElement>('button');
    first?.focus();
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') closeRef.current();
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
      previous?.focus?.();
    };
  }, []);

  return (
    <div className="scrim" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="dialog" role="dialog" aria-modal="true" aria-labelledby={titleId} ref={ref}>
        <div className="dialog-head">
          <h2 id={titleId}>{title}</h2>
          <button type="button" className="icon-btn" aria-label="Close" onClick={onClose}>
            <IconClose />
          </button>
        </div>
        <div className="dialog-body">{children}</div>
      </div>
    </div>
  );
}

export function Toast({ message }: { message: string | null }) {
  return (
    <div aria-live="polite" className="visually-hidden-container">
      {message && (
        <div className="toast" role="status">
          {message}
        </div>
      )}
    </div>
  );
}

/** Shown when newer ski data has been deployed while the planner was open. The plan is in the address, so reloading keeps it. */
export function UpdateBanner({ onDismiss }: { onDismiss: () => void }) {
  return (
    <div className="update-banner" role="status">
      <span>Newer ski data is available.</span>
      <button type="button" className="btn btn-primary" onClick={() => window.location.reload()}>
        Reload
      </button>
      <button type="button" className="btn btn-quiet" onClick={onDismiss}>
        Not now
      </button>
    </div>
  );
}
