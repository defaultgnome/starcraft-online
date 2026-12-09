// The selected Unit's Actions, and the way to the previous and next Unit (Q/R).
import { For, Show } from "solid-js";
import { IconButton } from "../../ui/IconButton";
import { action_labels, isBuilt } from "./action-words";
import type { Play } from "./play-state";

export function ActionBar(props: {
  play: Play;
  /** The selected Unit's name. */
  unit: string;
  selected: boolean;
  /** Said while no Unit is selected. */
  hint: string;
}) {
  return (
    <div class="flex min-w-0 flex-col gap-2">
      <div class="flex items-center gap-2">
        <IconButton
          icon="chevron-left"
          label="Previous unit (Q)"
          onClick={() => props.play.cycle(-1)}
        />
        <IconButton
          icon="chevron-right"
          label="Next unit (R)"
          onClick={() => props.play.cycle(1)}
        />
        <p class="t0 min-w-0 text-sm font-semibold">
          <Show when={props.selected} fallback={props.hint}>
            {props.unit}
          </Show>
        </p>
      </div>
      <div class="flex flex-wrap gap-2.5 p-0.5 empty:hidden">
        <For each={props.play.actions()}>
          {(kind) => (
            <button
              type="button"
              data-option
              class={["fr chip max-md:!h-11", { "is-sel": props.play.action() === kind }]}
              aria-pressed={props.play.action() === kind ? "true" : "false"}
              disabled={!isBuilt(kind)}
              title={isBuilt(kind) ? undefined : "Not built yet"}
              onClick={() => props.play.chooseAction(kind)}
            >
              {action_labels[kind]}
            </button>
          )}
        </For>
      </div>
    </div>
  );
}
