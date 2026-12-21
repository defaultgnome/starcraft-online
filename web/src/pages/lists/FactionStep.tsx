import type { JSX } from "@solidjs/web";
import { For, Show } from "solid-js";
import type { ListInput } from "../../gen/api";
import type { ContentData, FactionCardId } from "../../gen/data";
import { RESOURCE_NAMES } from "../../ui/values";
import { Abilities } from "./Abilities";
import { AddRemove } from "./AddRemove";
import { CatalogPanel, SectionHead } from "./CatalogPanel";
import { matches, unlocked } from "./catalog";
import { slotsLine } from "./list-math";

/** One Faction Card, and the Creep or Virus Card when that card's ability asks for one. */
export function FactionStep(props: {
  content: ContentData;
  draft: ListInput;
  /** The engine's answer for the chosen Faction Card (R-012). */
  creep_card_wanted: boolean;
  /** The engine's answer for the chosen Faction Card (INFESTATION). */
  virus_card_wanted: boolean;
  onFactionCard: (id: FactionCardId) => void;
  onChange: (patch: Partial<ListInput>) => void;
}) {
  const factions = () =>
    props.content.faction_cards.filter((card) => card.faction === props.draft.faction);
  const toggleFaction = (id: FactionCardId) =>
    props.draft.faction_card === id
      ? props.onChange({ faction_card: null, creep_card: null, virus_card: null })
      : props.onFactionCard(id);
  const creeps = () =>
    props.content.creep_cards.filter((card) => unlocked(card, props.draft.faction_card));
  return (
    <CatalogPanel title="Faction">
      {(search) => (
        <>
          <SectionHead title="Faction card" note="Choose 1" />
          <For each={factions().filter((card) => matches(card.name, search()))}>
            {(card) => (
              <Pick
                name={card.name}
                line={[
                  slotsLine(card.slots),
                  `${card.resource} ${RESOURCE_NAMES[card.faction]}`,
                ].join(" · ")}
                chosen={props.draft.faction_card === card.id}
                onToggle={() => toggleFaction(card.id)}
              >
                <Abilities abilities={card.abilities} faction={card.faction} />
              </Pick>
            )}
          </For>
          <Show when={props.creep_card_wanted}>
            <SectionHead title="Creep card" note="Unlocked" />
            <For each={creeps().filter((card) => matches(card.name, search()))}>
              {(card) => (
                <Pick
                  name={card.name}
                  line={`${card.cost_gas} gas`}
                  chosen={props.draft.creep_card === card.id}
                  onToggle={() =>
                    props.onChange({
                      creep_card: props.draft.creep_card === card.id ? null : card.id,
                    })
                  }
                >
                  <Abilities abilities={card.abilities} faction="zerg" />
                </Pick>
              )}
            </For>
          </Show>
          <Show when={props.virus_card_wanted}>
            <SectionHead title="Virus card" note="Choose 1" />
            <For each={props.content.virus_cards.filter((card) => matches(card.name, search()))}>
              {(card) => (
                <Pick
                  name={card.name}
                  line={`${card.cost_gas} gas`}
                  chosen={props.draft.virus_card === card.id}
                  onToggle={() =>
                    props.onChange({
                      virus_card: props.draft.virus_card === card.id ? null : card.id,
                    })
                  }
                >
                  <Abilities abilities={card.abilities} faction="zerg" />
                </Pick>
              )}
            </For>
          </Show>
        </>
      )}
    </CatalogPanel>
  );
}

function Pick(props: {
  name: string;
  line: string;
  chosen: boolean;
  onToggle: () => void;
  children: JSX.Element;
}) {
  return (
    <div class={["fr row !gap-3 py-2", { "is-sel": props.chosen }]}>
      <div class="flex min-w-0 flex-1 flex-col leading-tight">
        <span class="rt py-1 text-base">{props.name}</span>
        <span class="tl text-[13px]">{props.line}</span>
        {props.children}
      </div>
      <AddRemove name={props.name} chosen={props.chosen} onToggle={() => props.onToggle()} />
    </div>
  );
}
