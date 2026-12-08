import type { JSX } from "@solidjs/web";
import { createUniqueId, For, Show } from "solid-js";
import type { ListInput } from "../../gen/api";
import type { ContentData, FactionCardId } from "../../gen/data";
import { RESOURCE_NAMES } from "../../ui/values";
import { Abilities } from "./Abilities";
import { CatalogPanel, SectionHead } from "./CatalogPanel";
import { matches } from "./catalog";
import { wantsCreep } from "./list-issues";
import { slotsLine } from "./list-math";

/** One Faction Card, and the Creep Card when that card's ability asks for one. */
export function FactionStep(props: {
  content: ContentData;
  draft: ListInput;
  onFactionCard: (id: FactionCardId) => void;
  onChange: (patch: Partial<ListInput>) => void;
}) {
  const faction_group = createUniqueId();
  const creep_group = createUniqueId();
  const factions = () =>
    props.content.faction_cards.filter((card) => card.faction === props.draft.faction);
  const creeps = () =>
    props.content.creep_cards.filter(
      (card) =>
        card.faction_card_required === null ||
        card.faction_card_required === props.draft.faction_card,
    );
  return (
    <CatalogPanel title="Faction">
      {(search) => (
        <>
          <SectionHead title="Faction card" note="Choose 1" />
          <For each={factions().filter((card) => matches(card.name, search()))}>
            {(card) => (
              <Radio
                group={faction_group}
                name={card.name}
                line={[
                  slotsLine(card.slots),
                  `${card.resource} ${RESOURCE_NAMES[card.faction]}`,
                ].join(" · ")}
                chosen={props.draft.faction_card === card.id}
                onChoose={() => props.onFactionCard(card.id)}
              >
                <Abilities abilities={card.abilities} faction={card.faction} />
              </Radio>
            )}
          </For>
          <Show when={wantsCreep(props.draft.faction_card, props.content)}>
            <SectionHead title="Creep card" note="Unlocked" />
            <For each={creeps().filter((card) => matches(card.name, search()))}>
              {(card) => (
                <Radio
                  group={creep_group}
                  name={card.name}
                  line={`${card.cost_gas} gas`}
                  chosen={props.draft.creep_card === card.id}
                  onChoose={() => props.onChange({ creep_card: card.id })}
                >
                  <Abilities abilities={card.abilities} faction="zerg" />
                </Radio>
              )}
            </For>
          </Show>
        </>
      )}
    </CatalogPanel>
  );
}

function Radio(props: {
  group: string;
  name: string;
  line: string;
  chosen: boolean;
  onChoose: () => void;
  children: JSX.Element;
}) {
  const id = createUniqueId();
  return (
    <div class={["fr row !gap-3 py-2", { "is-sel": props.chosen }]}>
      <input
        id={id}
        type="radio"
        class="accent-e3 size-5 flex-none"
        name={props.group}
        checked={props.chosen}
        onChange={() => props.onChoose()}
      />
      <div class="flex min-w-0 flex-1 flex-col leading-tight">
        <label for={id} class="flex cursor-pointer flex-col py-1">
          <span class="rt text-base">{props.name}</span>
          <span class="tl text-[13px]">{props.line}</span>
        </label>
        {props.children}
      </div>
    </div>
  );
}
