// A pick's entries as chips: weapons and targets, Markers, casualties.
import { For, Show } from "solid-js";
import type { Menu } from "./menu";

export function PickMenu(props: { menu: Menu | null }) {
  return (
    <Show when={props.menu}>
      {(menu) => (
        <div class="flex min-w-0 flex-wrap items-center gap-x-5 gap-y-1.5">
          <For each={menu().rows.filter((row) => row.length > 0)} keyed={false}>
            {(row) => (
              <div class="flex max-h-24 flex-wrap gap-2.5 overflow-y-auto p-0.5">
                <For each={row()} keyed={false}>
                  {(entry) => (
                    <button
                      type="button"
                      data-option
                      class={["fr chip max-md:!h-11", { "is-sel": entry().selected }]}
                      aria-pressed={entry().selected ? "true" : "false"}
                      onClick={() => entry().choose()}
                    >
                      {entry().label}
                    </button>
                  )}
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
