// The ability being aimed: its name and printed words. Its picks are chips in the PickMenu.
import { Show } from "solid-js";

export function AbilityPicker(props: { ability: { name: string; text: string } | null }) {
  return (
    <Show when={props.ability}>
      {(ability) => (
        <div class="max-h-20 overflow-y-auto">
          <p class="t0 text-sm font-semibold">{ability().name}</p>
          <p class="tl text-xs">{ability().text}</p>
        </div>
      )}
    </Show>
  );
}
