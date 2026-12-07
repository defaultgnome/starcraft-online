/** Gradients and the honeycomb pattern that marks and emblems refer to. Mount once. */
export function SvgDefs() {
  return (
    <svg width="0" height="0" class="absolute" aria-hidden="true">
      <defs>
        <linearGradient id="gg" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" style={{ "stop-color": "var(--ehi)" }} />
          <stop offset=".55" style={{ "stop-color": "var(--e3)" }} />
          <stop offset="1" style={{ "stop-color": "var(--e2)" }} />
        </linearGradient>
        <linearGradient id="gd" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0" style={{ "stop-color": "var(--bg2)" }} />
          <stop offset="1" style={{ "stop-color": "var(--bg0)" }} />
        </linearGradient>
        <pattern id="hexp" width="17.32" height="30" patternUnits="userSpaceOnUse">
          <path
            d="M8.66 0L17.32 5V15L8.66 20L0 15V5Z M8.66 20V30"
            fill="none"
            style={{ stroke: "var(--ehi)" }}
            stroke-width=".8"
          />
        </pattern>
      </defs>
    </svg>
  );
}
