// A pick's entries as chips: weapons and targets, Markers, casualties. A second click fires.
import { For, Show } from "solid-js";
import { ChipButton } from "../../ui/ChipButton";
import type { Play } from "./play-state";

export function PickMenu(props: { play: Play }) {
  return (
    <Show when={props.play.menu()}>
      {(menu) => (
        <div class="flex min-w-0 flex-wrap items-center gap-x-5 gap-y-1.5">
          <For each={menu().rows.filter((row) => row.length > 0)} keyed={false}>
            {(row) => (
              <div
                class={[
                  "flex max-h-24 flex-wrap gap-2.5 overflow-y-auto p-0.5",
                  // Targets are tapped on the board; the chips stay for the keyboard and readers.
                  row()[0]?.onBoard && "sr-only",
                ]}
              >
                <For each={row()} keyed={false}>
                  {(entry) => {
                    const target = () => ({ kind: "entry", entry: entry() }) as const;
                    return (
                      <ChipButton
                        pressed={entry().selected}
                        title={props.play.ready(target()) ? "Click again to choose" : undefined}
                        onClick={() => props.play.fire(target())}
                      >
                        {entry().label}
                        {props.play.ready(target()) ? " ✓" : ""}
                      </ChipButton>
                    );
                  }}
                </For>
              </div>
            )}
          </For>
          <p class="tl basis-full text-xs empty:hidden">{menu().note}</p>
        </div>
      )}
    </Show>
  );
}
