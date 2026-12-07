import { For, Show } from "solid-js";
import { formatMinerals } from "../ui/values";
import { GroupHead } from "./GroupHead";
import type { CardModel } from "./view-model";

const statuses = {
  ready: { label: "Ready", pill: "st-ok", frame: "" },
  active: { label: "Activated", pill: "st-eq", frame: "is-act" },
  spent: { label: "Spent", pill: "st-lock", frame: "is-off" },
};

export function CardsView(props: { cards: CardModel[] }) {
  return (
    <>
      <GroupHead label="Cards" count={props.cards.length} />
      <For each={props.cards}>
        {(card) => (
          <div
            class={[
              "fr flex flex-none flex-col gap-2 px-3 pt-2.5 pb-3",
              statuses[card.status].frame,
            ]}
          >
            <div class="flex items-start gap-2">
              <div class="flex min-w-0 flex-1 flex-col leading-tight">
                <span class="rt x text-xs">{card.name}</span>
                <span class="tl text-[11px]">{formatMinerals(card.worth)}</span>
              </div>
              <span class={["pill", statuses[card.status].pill]}>
                {statuses[card.status].label}
              </span>
            </div>
            <Show when={card.abilities.length > 0}>
              <div class="flex flex-wrap gap-1.5">
                <For each={card.abilities}>
                  {/* Not buttons until the game pillar can play them. */}
                  {(ability) => (
                    <span class="fr abl !cursor-default leading-[26px]">{ability}</span>
                  )}
                </For>
              </div>
            </Show>
          </div>
        )}
      </For>
    </>
  );
}
