// Over the board: the banners that announce a round, a phase or a turn, and the last few event
// lines. Neither takes a tap.
import { For, Show } from "solid-js";
import { dock_bottom_px } from "./ring-layout";
import type { Feedback, ShownBanner } from "./feedback";

export function Banners(props: { feedback: Feedback }) {
  const of = (kind: ShownBanner["kind"]) =>
    props.feedback.banners().filter((banner) => banner.kind === kind);
  return (
    <div class="pointer-events-none absolute inset-0 z-10" aria-live="polite">
      <div class="absolute inset-x-0 top-1/2 flex -translate-y-1/2 flex-col gap-2 text-center">
        <For each={of("big")}>
          {(banner) => (
            <div
              class="band flex h-24 flex-col items-center justify-center"
              style={{ "--band-ms": `${banner.ms}ms` }}
            >
              <span class="block text-[40px] leading-none font-bold tracking-[0.3em] uppercase">
                {banner.title}
              </span>
              <Show when={banner.sub}>
                <span class="td mt-1 block text-lg tracking-widest uppercase">{banner.sub}</span>
              </Show>
            </div>
          )}
        </For>
      </div>
      {/* Under the turn pill (PlayControls), which sits under the tools on a narrow board. */}
      <div
        class={[
          "banner absolute top-32 left-1/2 flex flex-col gap-1 text-center",
          "@max-[44rem]:top-46",
        ]}
      >
        <For each={of("small")}>
          {(banner) => (
            <div class="panel px-4 py-1.5 text-sm whitespace-nowrap">{banner.title}</div>
          )}
        </For>
      </div>
      <Feed feedback={props.feedback} />
    </div>
  );
}

function Feed(props: { feedback: Feedback }) {
  return (
    <ul
      class="pointer-events-none absolute left-4 flex max-w-[30%] flex-col gap-1"
      style={{ bottom: `${dock_bottom_px + 8}px` }}
    >
      <For each={props.feedback.feed()}>
        {(line) => (
          <li
            class={[
              "td panel px-2 py-0.5 text-xs transition-opacity duration-400",
              { "opacity-0": props.feedback.fading().includes(line.id) },
            ]}
          >
            {line.text}
          </li>
        )}
      </For>
    </ul>
  );
}
