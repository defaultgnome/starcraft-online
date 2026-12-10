import type { JSX } from "@solidjs/web";
import { children, Show } from "solid-js";
import { ToolsBar } from "./ToolsBar";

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
export function BoardSlot(props: {
  children?: JSX.Element;
  overlay?: JSX.Element;
  /** Floats over the bottom edge, so it never changes the board's size. */
  controls?: JSX.Element;
}) {
  // Resolved once: each read of `props.children` would build another board.
  const board = children(() => props.children);
  return (
    // Overlays sit beside the `data-board` section: Tab on their buttons must not drive the ruler.
    <div class="relative flex min-h-0 min-w-0 flex-1 flex-col max-md:gap-2">
      <section
        class="panel flex min-h-0 flex-1 items-center justify-center overflow-hidden md:min-h-60"
        aria-label="Battlefield"
        // biome-ignore lint/a11y/noNoninteractiveTabindex: Tab on the board drives the ruler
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
          when={board()}
          fallback={
            <div class="relative flex flex-col items-center gap-2.5">
              <span class="h2 text-[44px] opacity-15">Map</span>
              <span class="cap td !text-[10px]">The board lands with the game pillar</span>
            </div>
          }
        >
          {board()}
        </Show>
        {props.overlay}
      </section>
      {/* Beside the board's own Fit button (top-4 right-4, 40 px wide). */}
      <div class="absolute top-4 right-16 z-10">
        <ToolsBar />
      </div>
      {/* From md up it floats over the bottom edge; the bar alone takes clicks. */}
      <div class="pointer-events-none z-10 md:absolute md:inset-x-2 md:bottom-2">
        <div class="pointer-events-auto">{props.controls}</div>
      </div>
    </div>
  );
}
