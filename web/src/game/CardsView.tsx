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
  /** What is left to pay, e.g. "2 CP"; null once paid or unknown. */
  due?: string | null;
  /** Locks a card in, or takes a locked one out. */
  onPay(index: number): void;
}

/**
 * One line per card: value, name, status, ⓘ with what it is worth and its abilities. A card in
 * `usable` (by `index`) can be clicked to use its ability, except while paying.
 */
export function CardsView(props: {
  cards: CardModel[];
  pay?: CardPaying;
  usable?: number[];
  onUse?: (index: number) => void;
}) {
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
  const usable = (card: CardModel) =>
    !paying() && card.index !== null && props.usable?.includes(card.index) === true;
  const click = (card: CardModel) => {
    const { index } = card;
    if (index === null) return;
    if (!isPaid(card) && armed() !== index) return void setArmed(index);
    setArmed(null);
    props.pay?.onPay(index);
  };
  const line = (card: CardModel) => (
    <>
      <Name card={card} />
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
  // A usable card's line is one button over the whole row; the ⓘ sits above it.
  const useLine = (card: CardModel) => (
    <Show when={usable(card)} fallback={line(card)}>
      <button
        type="button"
        title={`Use ${card.name}`}
        class="flex min-w-0 flex-1 items-center gap-2 text-left after:absolute after:inset-0"
        onClick={() => card.index !== null && props.onUse?.(card.index)}
      >
        {line(card)}
      </button>
    </Show>
  );
  return (
    <div class={["flex flex-col gap-2", { "fr is-sel animate-pulse p-1.5": paying() }]}>
      <Show when={props.pay?.due}>
        {(due) => <p class="t0 text-center text-sm font-semibold">{due()} to pay</p>}
      </Show>
      <GroupHead label="Cards" count={props.cards.length} />
      <For each={props.cards}>
        {(card) => (
          <div
            class={[
              "fr flex flex-none items-center gap-2 px-3 py-1.5",
              offered(card) ? "is-act" : statuses[card.status].frame,
              { "ring-ehi ring-1": card.index !== null && armed() === card.index },
              { "is-hover relative": usable(card) },
            ]}
          >
            <Show when={offered(card)} fallback={useLine(card)}>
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
