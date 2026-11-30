import type { SVGProps } from 'react';

type P = SVGProps<SVGSVGElement>;

const base = (p: P): P => ({
  width: 20,
  height: 20,
  viewBox: '0 0 24 24',
  fill: 'none',
  stroke: 'currentColor',
  strokeWidth: 2,
  strokeLinecap: 'round',
  strokeLinejoin: 'round',
  'aria-hidden': true,
  focusable: false,
  ...p,
});

export const IconLift = (p: P) => (
  <svg {...base(p)}>
    <path d="M3 4l18 5" />
    <path d="M12 6.5V10" />
    <rect x="6" y="10" width="12" height="10" rx="2.5" />
    <path d="M6 14h12" />
  </svg>
);

export const IconSki = (p: P) => (
  <svg {...base(p)}>
    <circle cx="15" cy="4.5" r="1.8" />
    <path d="M7 9l5 1 3 3-2 4" />
    <path d="M12 10l-3 5 4 1" />
    <path d="M3 17l16 5" />
  </svg>
);

export const IconWalk = (p: P) => (
  <svg {...base(p)}>
    <circle cx="13" cy="4.5" r="1.8" />
    <path d="M10 21l2-6 3 3v3" />
    <path d="M8 11l3-3 3 3 3 1" />
    <path d="M12 15V8" />
  </svg>
);

export const IconBus = (p: P) => (
  <svg {...base(p)}>
    <rect x="5" y="3.5" width="14" height="14" rx="2.5" />
    <path d="M5 11h14" />
    <path d="M8 17.5V20M16 17.5V20" />
    <circle cx="8.5" cy="14.2" r="0.6" fill="currentColor" />
    <circle cx="15.5" cy="14.2" r="0.6" fill="currentColor" />
  </svg>
);

/** A rifugio: pitched roof over a cabin. */
export const IconHut = (p: P) => (
  <svg {...base(p)}>
    <path d="M3 11.5L12 4l9 7.5" />
    <path d="M5.5 10v10h13V10" />
    <path d="M10 20v-5h4v5" />
  </svg>
);

/** A pass: the saddle between two peaks. */
export const IconPass = (p: P) => (
  <svg {...base(p)}>
    <path d="M2 20l6-13 4 7 2-3 8 9" />
    <path d="M10.6 11.6l1.4 2.4 1.4-2.1" />
  </svg>
);

/** A village: houses and a church spire. */
export const IconVillage = (p: P) => (
  <svg {...base(p)}>
    <path d="M3 20v-7l4-3 4 3v7" />
    <path d="M11 20V9l3.5-5L18 9v11" />
    <path d="M14.5 4V2" />
    <path d="M2 20h20" />
  </svg>
);

export const IconSearch = (p: P) => (
  <svg {...base(p)}>
    <circle cx="11" cy="11" r="6.5" />
    <path d="M16 16l4.5 4.5" />
  </svg>
);

export const IconClose = (p: P) => (
  <svg {...base(p)}>
    <path d="M6 6l12 12M18 6L6 18" />
  </svg>
);

export const IconUp = (p: P) => (
  <svg {...base(p)}>
    <path d="M6 15l6-6 6 6" />
  </svg>
);

export const IconDown = (p: P) => (
  <svg {...base(p)}>
    <path d="M6 9l6 6 6-6" />
  </svg>
);

export const IconBookmark = (p: P) => (
  <svg {...base(p)}>
    <path d="M7 3.5h10v17l-5-3.5-5 3.5z" />
  </svg>
);

export const IconShare = (p: P) => (
  <svg {...base(p)}>
    <path d="M12 3v12" />
    <path d="M7.5 7.5L12 3l4.5 4.5" />
    <path d="M5 12v7.5h14V12" />
  </svg>
);

export const IconInfo = (p: P) => (
  <svg {...base(p)}>
    <circle cx="12" cy="12" r="8.5" />
    <path d="M12 11v5.5M12 7.6v.1" />
  </svg>
);

export const IconLocate = (p: P) => (
  <svg {...base(p)}>
    <circle cx="12" cy="12" r="3.5" />
    <path d="M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3" />
  </svg>
);

export const IconLoop = (p: P) => (
  <svg {...base(p)}>
    <path d="M4 12a8 8 0 0 1 14-5.3L20 9" />
    <path d="M20 4v5h-5" />
    <path d="M20 12a8 8 0 0 1-14 5.3L4 15" />
  </svg>
);

/** The app mark: two peaks with a route line, like the iPhone icon. */
export const Mark = (p: P) => (
  <svg width={28} height={28} viewBox="0 0 28 28" aria-hidden focusable={false} {...p}>
    <rect width="28" height="28" rx="7" fill="#2b2f6b" />
    <path d="M2 22l6-9 3 4 5-9 10 14z" fill="#f2c9bb" />
    <path d="M2 26l7-7 4 3 5-6 8 10z" fill="#fff" />
    <path d="M16.5 10.5l3 4-1.5 3 3 3" stroke="#8c34f2" strokeWidth="2.4" fill="none" strokeLinecap="round" strokeLinejoin="round" />
  </svg>
);
