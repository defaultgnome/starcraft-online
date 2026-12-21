import { For, Show } from "solid-js";
import { InfoPopover } from "../ui/InfoPopover";
import { GroupHead } from "./GroupHead";
import type { CardModel } from "./view-model";

const statuses = {
  ready: { label: "Ready", pill: "st-ok", frame: "" },
  active: { label: "Activated", pill: "st-eq", frame: "is-act" },
  spent: { label: "Exhausted", pill: "st-lock", frame: "is-off" },
};

/**
 * One line per card: value, name, status, ⓘ with what it is worth and its abilities. A card in
 * `usable` (by `held`) can be clicked to use its ability.
 */
export function CardsView(props: {
  cards: CardModel[];
  paying?: string | null;
  usable?: number[];
  onUse?: (held: number) => void;
}) {
  // While a payment is owed, the cards stay where the pick card's chips pay.
  const usable = (card: CardModel) =>
    !props.paying && card.held !== null && props.usable?.includes(card.held) === true;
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
              { "is-hover relative": usable(card) },
            ]}
          >
            <Show when={usable(card)} fallback={<Name card={card} />}>
              <button
                type="button"
                title={`Use ${card.name}`}
                class={[
                  "flex min-w-0 flex-1 items-center gap-2 text-left",
                  "after:absolute after:inset-0",
                ]}
                onClick={() => card.held !== null && props.onUse?.(card.held)}
              >
                <Name card={card} />
              </button>
            </Show>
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

function Name(props: { card: CardModel }) {
  return (
    <>
      <Show when={props.card.value !== null}>
        <span class="rt x flex-none text-xs">({props.card.value})</span>
      </Show>
      <span class="rt x min-w-0 flex-1 text-[10px]">
        <For each={props.card.name.match(/\([^)]*\)|\S+/g) ?? [props.card.name]}>
          {(word) => <span class="block">{word}</span>}
        </For>
      </span>
    </>
  );
}
