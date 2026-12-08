import type { JSX } from "@solidjs/web";
import { Show } from "solid-js";

const corners = [
  "top-2.5 left-2.5 border-t-2 border-r-0 border-b-0 border-l-2",
  "top-2.5 right-2.5 border-t-2 border-r-2 border-b-0 border-l-0",
  "bottom-2.5 left-2.5 border-t-0 border-r-0 border-b-2 border-l-2",
  "right-2.5 bottom-2.5 border-t-0 border-r-2 border-b-2 border-l-0",
];

/**
 * Where the board goes: the game pillar passes its canvas as `children`. Focus inside
 * `data-board` is what lets Tab drive the ruler.
 */
export function BoardSlot(props: { children?: JSX.Element }) {
  return (
    <section
      class="panel flex min-h-0 flex-1 items-center justify-center overflow-hidden"
      aria-label="Battlefield"
      // biome-ignore lint/a11y/noNoninteractiveTabindex: the board takes focus so Tab drives the ruler
      tabindex="0"
      data-board
    >
      <svg class="absolute inset-0 size-full opacity-7" aria-hidden="true">
        <rect width="100%" height="100%" fill="url(#hexp)" />
      </svg>
      {corners.map((corner) => (
        <span class={["brk", corner]} />
      ))}
      <Show
        when={props.children}
        fallback={
          <div class="relative flex flex-col items-center gap-2.5">
            <span class="h2 text-[44px] opacity-15">Map</span>
            <span class="cap td !text-[10px]">The board lands with the game pillar</span>
          </div>
        }
      >
        {props.children}
      </Show>
    </section>
  );
}
