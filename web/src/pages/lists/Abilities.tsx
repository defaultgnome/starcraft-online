import { For, Show } from "solid-js";
import type { AbilityText, Faction } from "../../gen/data";
import { RESOURCE_NAMES } from "../../ui/values";

/** A card's abilities as printed, folded away under their names. */
export function Abilities(props: { abilities: AbilityText[]; faction: Faction }) {
  const cost = (ability: AbilityText) => {
    if (!ability.cost) return "";
    const amount = "amount" in ability.cost ? ability.cost.amount : "X";
    return ` · ${amount} ${RESOURCE_NAMES[props.faction]}`;
  };
  return (
    <Show when={props.abilities.length > 0}>
      <details class="t1 text-[13px]">
        <summary class="tl cursor-pointer py-1">
          {props.abilities.map((ability) => ability.name).join(", ")}
        </summary>
        <dl class="flex flex-col gap-1.5 pb-1">
          <For each={props.abilities}>
            {(ability) => (
              <div>
                <dt class="t0 font-semibold">
                  {ability.name}
                  <span class="tl capitalize">
                    {" "}
                    · {ability.kind}
                    {cost(ability)}
                  </span>
                </dt>
                <dd>{ability.text}</dd>
              </div>
            )}
          </For>
        </dl>
      </details>
    </Show>
  );
}
