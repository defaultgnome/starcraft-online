import { For, Show } from "solid-js";
import { InfoPopover } from "../ui/InfoPopover";
import { GroupHead } from "./GroupHead";
import type { CardModel } from "./view-model";

const statuses = {
  ready: { label: "Ready", pill: "st-ok", frame: "" },
  active: { label: "Activated", pill: "st-eq", frame: "is-act" },
  spent: { label: "Exhausted", pill: "st-lock", frame: "is-off" },
};

/** One line per card: value, name, status, ⓘ with what it is worth and its abilities. */
export function CardsView(props: { cards: CardModel[]; paying?: string | null }) {
  return (
    <div class={["flex flex-col gap-2", { "fr is-sel animate-pulse p-1.5": !!props.paying }]}>
      <Show when={props.paying}>
        {(due) => <p class="t0 text-center text-sm font-semibold">{due()} to pay</p>}
      </Show>
      <GroupHead label="Cards" count={props.cards.length} />
      <For each={props.cards}>
        {(card) => (
          <div
            class={[
              "fr flex flex-none items-center gap-2 px-3 py-1.5",
              statuses[card.status].frame,
            ]}
          >
            <Show when={card.value !== null}>
              <span class="rt x flex-none text-xs">({card.value})</span>
            </Show>
            <span class="rt x min-w-0 flex-1 text-[10px]">
              <For each={card.name.split(" ")}>{(word) => <span class="block">{word}</span>}</For>
            </span>
            <span class={["pill", statuses[card.status].pill]}>{statuses[card.status].label}</span>
            <InfoPopover label={`${card.name} info`}>
              <h2 class="h2 mb-1 text-base">{card.name}</h2>
              <Show when={card.worth}>
                {(worth) => <p class="tl mb-2 text-xs">Worth {worth()} when Exhausted</p>}
              </Show>
              <For each={card.abilities}>
                {(ability) => (
                  <p class="t1 mb-1.5">
                    <span class="t0 font-semibold">{ability.name}</span>
                    <br />
                    {ability.text}
                  </p>
                )}
              </For>
            </InfoPopover>
          </div>
        )}
      </For>
    </div>
  );
}
