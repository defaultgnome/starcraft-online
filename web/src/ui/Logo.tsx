import { Show } from "solid-js";

const OUTER = "120,6 222,64 222,186 120,244 18,186 18,64";
const FACE = "120,14 215,68 215,182 120,236 25,182 25,68";
const INNER = "120,30 200,76 200,174 120,220 40,174 40,76";
const WORD = { "font-family": "Saira, sans-serif", "font-stretch": "125%" };

export function Logo(props: { variant: "header" | "emblem" }) {
  return (
    <Show when={props.variant === "header"} fallback={<Emblem />}>
      <Wordmark />
    </Show>
  );
}

function Wordmark() {
  return (
    <div
      role="img"
      aria-label="StarCraft Online"
      class="flex flex-col leading-[.95] [text-shadow:0_0_12px_var(--glow)]"
    >
      <span class="x text-t0 text-[19px] font-extrabold tracking-[.04em]">StarCraft</span>
      <span class="x tl mt-[3px] flex items-center gap-1.5 text-[9.5px] font-bold tracking-[.42em]">
        <span class="to-e2 h-px flex-1 bg-linear-to-r from-transparent" />
        <span class="mr-[-.42em]">Online</span>
        <span class="from-e2 h-px flex-1 bg-linear-to-r to-transparent" />
      </span>
    </div>
  );
}

function Emblem() {
  return (
    <svg
      width="240"
      height="250"
      viewBox="0 0 240 250"
      role="img"
      aria-label="StarCraft Online"
      class="drop-shadow-[0_0_22px_var(--glow)]"
    >
      <polygon points={OUTER} fill="url(#gg)" />
      <polygon points={FACE} fill="url(#gd)" />
      <polygon points={INNER} fill="none" style={{ stroke: "var(--e1)" }} />
      <rect x="25" y="40" width="190" height="180" fill="url(#hexp)" opacity=".14" />
      <text
        x="120"
        y="128"
        text-anchor="middle"
        fill="url(#gg)"
        style={{ ...WORD, "font-size": "25px", "font-weight": "800", "letter-spacing": ".5px" }}
      >
        STARCRAFT
      </text>
      <path d="M44 146H80M160 146H196" style={{ stroke: "var(--e2)" }} stroke-width="1.2" />
      <text
        x="123"
        y="151"
        text-anchor="middle"
        style={{
          ...WORD,
          fill: "var(--tl)",
          "font-size": "13px",
          "font-weight": "700",
          "letter-spacing": "5px",
        }}
      >
        ONLINE
      </text>
    </svg>
  );
}
