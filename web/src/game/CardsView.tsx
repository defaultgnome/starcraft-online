import { createMemo, createSignal, For, Show } from "solid-js";
import { InfoPopover } from "../ui/InfoPopover";
import { GroupHead } from "./GroupHead";
import type { CardModel } from "./view-model";

const statuses = {
  ready: { label: "Ready", pill: "st-ok", frame: "" },
  active: { label: "Activated", pill: "st-eq", frame: "is-act" },
  spent: { label: "Exhausted", pill: "st-lock", frame: "is-off" },
};

/** The pay step of an ability being aimed: which cards may pay, and which are locked in. */
export interface CardPaying {
  /** By `CardModel.index`. */
  payable: number[];
  paid: number[];
  /** Locks a card in, or takes a locked one out. */
  onPay(index: number): void;
}

/** One line per card: name, status, ⓘ with what it is worth and its abilities. */
export function CardsView(props: { cards: CardModel[]; pay?: CardPaying }) {
  // Arm then fire: the card clicked once. A double-click is the two clicks. The end of a pay
  // step disarms, so the next one starts with two clicks again.
  const paying = createMemo(() => props.pay !== undefined);
  const [armed, setArmed] = createSignal<number | null>(() => {
    paying();
    return null;
  });
  const isPaid = (card: CardModel) =>
    card.index !== null && props.pay?.paid.includes(card.index) === true;
  const offered = (card: CardModel) =>
    card.index !== null && (isPaid(card) || props.pay?.payable.includes(card.index) === true);
  const click = (card: CardModel) => {
    const { index } = card;
    if (index === null) return;
    if (!isPaid(card) && armed() !== index) return void setArmed(index);
    setArmed(null);
    props.pay?.onPay(index);
  };
  const line = (card: CardModel) => (
    <>
      <span class="rt x min-w-0 flex-1 truncate text-xs" title={card.name}>
        {card.name}
      </span>
      <Show
        when={isPaid(card)}
        fallback={
          <span class={["pill", statuses[card.status].pill]}>{statuses[card.status].label}</span>
        }
      >
        <span class="pill st-eq">Paying</span>
      </Show>
    </>
  );
  return (
    <>
      <GroupHead label="Cards" count={props.cards.length} />
      <For each={props.cards}>
        {(card) => (
          <div
            class={[
              "fr flex flex-none items-center gap-2 px-3 py-1.5",
              offered(card) ? "is-act" : statuses[card.status].frame,
              { "ring-ehi ring-1": card.index !== null && armed() === card.index },
            ]}
          >
            <Show when={offered(card)} fallback={line(card)}>
              <button
                type="button"
                class="flex min-w-0 flex-1 cursor-pointer items-center gap-2 text-left"
                title={isPaid(card) ? "Click to take it back" : "Click twice to pay"}
                aria-pressed={isPaid(card) ? "true" : "false"}
                onClick={() => click(card)}
              >
                {line(card)}
              </button>
            </Show>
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
    </>
  );
}
