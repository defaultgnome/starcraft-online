import type { FactionChoice } from "./values";

const MARKS: Record<FactionChoice, string> = {
  terran:
    '<path fill="url(#gg)" d="M32 6L50 14V30C50 43 42 52 32 58C22 52 14 43 14 30V14Z' +
    ' M14 18L3 23L14 29Z M50 18L61 23L50 29Z"/>' +
    '<path d="M22 25L32 32L42 25M22 35L32 42L42 35" fill="none" style="stroke:var(--bg0)"' +
    ' stroke-width="4"/>',
  zerg:
    '<path fill="url(#gg)" d="M9 55C11 33 23 16 45 7C31 18 23 32 21 53Z' +
    " M22 59C26 41 36 28 55 19C43 30 35 42 33 57Z" +
    ' M37 61C41 51 47 42 59 36C51 44 47 51 47 61Z"/>',
  protoss:
    '<path fill="url(#gg)" d="M32 4L42 32L32 60L22 32Z' +
    " M18 14C7 25 7 39 18 50L21 45C14 37 14 27 21 19Z" +
    ' M46 14C57 25 57 39 46 50L43 45C50 37 50 27 43 19Z"/>' +
    '<path d="M32 14V50" style="stroke:var(--bg0)" stroke-width="2"/>',
  random:
    '<path fill="url(#gg)" d="M32 6L56 19L32 32L8 19Z"/>' +
    '<path fill="url(#gg)" opacity=".7" d="M8 19L32 32V58L8 45Z"/>' +
    '<path fill="url(#gg)" opacity=".5" d="M56 19V45L32 58V32Z"/>' +
    '<g style="fill:var(--bg0)"><ellipse cx="32" cy="19" rx="4" ry="2.4"/>' +
    '<circle cx="16" cy="32" r="2.6"/><circle cx="24" cy="44" r="2.6"/>' +
    '<circle cx="40" cy="44" r="2.6"/><circle cx="48" cy="32" r="2.6"/></g>',
};

export function FactionMark(props: { faction: FactionChoice; size?: number }) {
  return (
    <svg
      width={props.size ?? 56}
      height={props.size ?? 56}
      viewBox="0 0 64 64"
      aria-hidden="true"
      innerHTML={MARKS[props.faction]}
    />
  );
}
