import { For, Show } from "solid-js";
import type { ListInput } from "../../gen/api";
import type { ContentData, TacticalCard, TacticalCardId } from "../../gen/data";
import { saved_list_tactical_cards_max } from "../../gen/limits";
import { RESOURCE_NAMES } from "../../ui/values";
import { Abilities } from "./Abilities";
import { CatalogPanel } from "./CatalogPanel";
import { matches, offered } from "./catalog";
import { Stepper } from "./Stepper";

export function TacticalStep(props: {
  content: ContentData;
  draft: ListInput;
  onChange: (patch: Partial<ListInput>) => void;
}) {
  const chosen = () => props.draft.tactical_cards;
  const removeOne = (id: TacticalCardId) => {
    const at = chosen().indexOf(id);
    props.onChange({ tactical_cards: chosen().filter((_, index) => index !== at) });
  };
  const cards = () =>
    offered(props.content.tactical_cards, props.draft.faction, props.draft.faction_card);
  return (
    <CatalogPanel title="Tactical cards">
      {(search) => (
        <For each={cards().filter((card) => matches(card.name, search()))}>
          {(card) => {
            const copies = () => chosen().filter((each) => each === card.id).length;
            const full = () =>
              (card.unique && copies() > 0) || chosen().length >= saved_list_tactical_cards_max;
            return (
              <div class={["fr row flex-wrap !gap-2.5 py-2", { "is-sel": copies() > 0 }]}>
                <div class="flex min-w-0 flex-1 flex-col leading-tight max-md:basis-full">
                  <span class="rt text-base">{card.name}</span>
                  <Abilities abilities={card.abilities} faction={card.faction} />
                </div>
                <span class="num w-16 text-sm">{card.cost_gas} gas</span>
                <Provides card={card} />
                <Stepper
                  label={`${card.name} copies`}
                  value={card.unique ? `${copies()}/1` : String(copies())}
                  fewer={{ label: `Remove one ${card.name}`, off: copies() === 0 }}
                  more={{ label: `Add ${card.name}`, off: full() }}
                  onStep={(by) =>
                    by < 0
                      ? removeOne(card.id)
                      : props.onChange({ tactical_cards: [...chosen(), card.id] })
                  }
                />
              </div>
            );
          }}
        </For>
      )}
    </CatalogPanel>
  );
}

/** The Army Slots a card opens and the resource it gives. */
function Provides(props: { card: TacticalCard }) {
  const slots = () => Object.entries(props.card.slots).filter(([, count]) => count > 0);
  return (
    <span class="flex w-44 flex-wrap gap-1.5 max-md:w-auto max-md:flex-1">
      <For each={slots()}>
        {([slot, count]) => (
          <span class="pill t1">
            +{count} {slot}
          </span>
        )}
      </For>
      <Show when={props.card.resource > 0}>
        <span class="pill tl">
          {props.card.resource} {RESOURCE_NAMES[props.card.faction]}
        </span>
      </Show>
    </span>
  );
}
