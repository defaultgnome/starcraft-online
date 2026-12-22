// SVG bodies on a 24x24 stroke grid. Static strings only: they are injected as markup.
const hexagon = "M12 2l8.5 5v10L12 22l-8.5-5V7z";
const eye =
  '<path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>';

export const ICONS = {
  play: `<path d="${hexagon}"/><path d="M10 8.5l5 3.5-5 3.5z" fill="currentColor"/>`,
  lists: '<path d="M4 6h16M4 12h16M4 18h10"/>',
  ranks: '<path d="M5 20V12M12 20V5M19 20v-6"/>',
  download: '<path d="M12 3v12M7 10l5 5 5-5M4 21h16"/>',
  history: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  profile: '<circle cx="12" cy="8.5" r="3.8"/><path d="M4.5 20c1.2-4 4-6 7.5-6s6.3 2 7.5 6"/>',
  settings:
    '<circle cx="12" cy="12" r="3"/><path d="M12 2.5v3M12 18.5v3M2.5 12h3M18.5 12h3' +
    'M5.3 5.3l2.1 2.1M16.6 16.6l2.1 2.1M5.3 18.7l2.1-2.1M16.6 7.4l2.1-2.1"/>',
  report: '<path d="M12 3l9.5 17h-19z"/><path d="M12 10v4.5M12 17.2v.3"/>',
  rules: '<path d="M5 4h11l3 3v13H5z"/><path d="M9 10h6M9 14h6M9 18h3"/>',
  updates:
    '<path d="M4 10v4h3l6 4V6L7 10z"/><path d="M16.5 9a4 4 0 0 1 0 6M19 6.5a7.5 7.5 0 0 1 0 11"/>',
  "sign-out": '<path d="M10 4H4v16h6M15 8l4 4-4 4M19 12H9"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5v.3"/>',
  alert: '<circle cx="12" cy="12" r="9"/><path d="M12 7v6M12 16.5v.3"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M21 21l-5-5"/>',
  filter: '<path d="M3 5h18l-7 8v6l-4 2v-8z"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  pencil: '<path d="M4 20h4L19 9l-4-4L4 16z"/>',
  bell: '<path d="M6 16V11a6 6 0 0 1 12 0v5l2 2H4z"/><path d="M10 20a2 2 0 0 0 4 0"/>',
  timer: '<circle cx="12" cy="13" r="8"/><path d="M12 9v4l2.5 2M9 2h6"/>',
  "game-menu": '<path d="M5 21V4M5 4h12l-2 4 2 4H5"/>',
  ruler: '<path d="M3 16L16 3l5 5L8 21z"/><path d="M7 12l2 2M10 9l2 2M13 6l2 2"/>',
  "line-of-sight": eye,
  grid: '<path d="M3 3h18v18H3zM9 3v18M15 3v18M3 9h18M3 15h18"/>',
  zones: '<path d="M3 4h18v16H3z"/><path d="M3 10h18M7 4v6M12 4v6M17 4v6"/>',
  models:
    '<circle cx="9" cy="8" r="3.2"/><path d="M3 20c.8-3.4 3-5.2 6-5.2s5.2 1.8 6 5.2"/>' +
    '<path d="M16 5.2a3.2 3.2 0 0 1 0 6.2M18 14.6c1.6.6 2.6 2.4 3 5.4"/>',
  cards: '<rect x="6" y="3" width="13" height="17"/><path d="M3 7v14h12"/>',
  back: '<path d="M15 5l-7 7 7 7"/>',
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
  "chevron-left": '<path d="M15 6l-6 6 6 6"/>',
  "chevron-right": '<path d="M9 6l6 6-6 6"/>',
  "chevron-down": '<path d="M6 9l6 6 6-6"/>',
  check: '<path d="M5 12l5 5 9-10"/>',
  move: '<path d="M4 12h15M13 6l6 6-6 6"/>',
  run: '<path d="M4 6l6 6-6 6M12 6l6 6-6 6"/>',
  disengage: '<path d="M3 4v16M3 12h16M13 6l6 6-6 6"/>',
  hold: '<path d="M12 3l8 3v6c0 5-3.5 7.5-8 9-4.5-1.5-8-4-8-9V6z"/>',
  deploy: '<path d="M12 3v12M6 10l6 6 6-6M4 21h16"/>',
  "ranged-attack": '<circle cx="12" cy="12" r="7"/><path d="M12 2v6M12 16v6M2 12h6M16 12h6"/>',
  charge: '<path d="M13 2L5 14h6l-1 8 8-12h-6z"/>',
  "close-combat": '<path d="M5 5l14 14M19 5L5 19M3 9l6-6M21 9l-6-6"/>',
  sabotage: '<path d="M12 3c1 4 5 6 5 11a5 5 0 0 1-10 0c0-2 1-3 2-4 0 2 1 3 2 3 0-4-1-6 1-10z"/>',
  gather: '<path d="M12 3l8 9-8 9-8-9z"/>',
  ability: '<path d="M12 2l2.5 7.5L22 12l-7.5 2.5L12 22l-2.5-7.5L2 12l7.5-2.5z"/>',
  lock: '<rect x="5" y="11" width="14" height="10"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  eye,
  reset: '<path d="M4 12a8 8 0 1 0 2.6-5.9M4 4v5h5"/>',
  "turn-left": '<path d="M4 12a8 8 0 1 0 2.6-5.9M4 4v5h5"/>',
  "turn-right": '<path d="M20 12a8 8 0 1 1-2.6-5.9M20 4v5h-5"/>',
  fit: '<path d="M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5"/>',
  "eye-off": `${eye}<path d="M4 4l16 16"/>`,
  discord:
    '<path d="M5 6c4-2 10-2 14 0l2 11c-2 2-4 2-5 2l-1-2c-2 .6-4 .6-6 0l-1 2c-1 0-3 0-5-2z"/>' +
    '<circle cx="9" cy="12" r="1"/><circle cx="15" cy="12" r="1"/>',
} as const;

export type IconName = keyof typeof ICONS;
