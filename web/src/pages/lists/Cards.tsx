import type { JSX } from "@solidjs/web";
import { For, Show } from "solid-js";
import type { ListInput } from "../../gen/api";
import type { ContentData, TacticalCardId } from "../../gen/data";
import { Button } from "../../ui/Button";
import { Panel } from "../../ui/Panel";
import { RESOURCE_NAMES } from "../../ui/values";
import { Abilities } from "./Abilities";
import { slotsLine, tactical_cards_max } from "./list-math";

interface Props {
  content: ContentData;
  draft: ListInput;
  onChange: (patch: Partial<ListInput>) => void;
}

/** The Faction, Tactical and (Zerg) Creep Cards of the list. Nothing here judges legality. */
export function Cards(props: Props) {
  return (
    <div class="grid items-start gap-6 md:grid-cols-2">
      <FactionCards {...props} />
      <TacticalCards {...props} />
      <Show when={props.draft.faction === "zerg"}>
        <CreepCards {...props} />
      </Show>
    </div>
  );
}

function FactionCards(props: Props) {
  const cards = () =>
    props.content.faction_cards.filter((card) => card.faction === props.draft.faction);
  return (
    <CardPanel title="Faction card">
      <For each={cards()}>
        {(card) => (
          <CardRow
            name={card.name}
            line={`${slotsLine(card.slots)} · ${card.resource} ${RESOURCE_NAMES[card.faction]}`}
            selected={props.draft.faction_card === card.id}
            abilities={<Abilities abilities={card.abilities} faction={card.faction} />}
          >
            <Choice
              name={card.name}
              chosen={props.draft.faction_card === card.id}
              onToggle={(chosen) => props.onChange({ faction_card: chosen ? card.id : null })}
            />
          </CardRow>
        )}
      </For>
    </CardPanel>
  );
}

function TacticalCards(props: Props) {
  const cards = () =>
    props.content.tactical_cards.filter((card) => card.faction === props.draft.faction);
  const chosen = () => props.draft.tactical_cards;
  const copies = (id: TacticalCardId) => chosen().filter((each) => each === id).length;
  const removeOne = (id: TacticalCardId) => {
    const at = chosen().indexOf(id);
    props.onChange({ tactical_cards: chosen().filter((_, index) => index !== at) });
  };
  const required = (id: string | null) =>
    props.content.faction_cards.find((card) => card.id === id)?.name;
  return (
    <CardPanel title="Tactical cards" count={chosen().length}>
      <For each={cards()}>
        {(card) => (
          <CardRow
            name={copies(card.id) > 1 ? `${card.name} ×${copies(card.id)}` : card.name}
            line={[
              `${card.cost_gas} gas`,
              slotsLine(card.slots),
              `${card.resource} ${RESOURCE_NAMES[card.faction]}`,
              card.unique ? "Unique" : "",
              card.faction_card_required ? `Needs ${required(card.faction_card_required)}` : "",
            ]
              .filter(Boolean)
              .join(" · ")}
            selected={copies(card.id) > 0}
            abilities={<Abilities abilities={card.abilities} faction={card.faction} />}
          >
            <Show when={copies(card.id) > 0}>
              <Button size="small" onClick={() => removeOne(card.id)}>
                Remove
                <span class="sr-only"> {card.name}</span>
              </Button>
            </Show>
            <Button
              size="small"
              disabled={chosen().length >= tactical_cards_max}
              onClick={() => props.onChange({ tactical_cards: [...chosen(), card.id] })}
            >
              Add
              <span class="sr-only"> {card.name}</span>
            </Button>
          </CardRow>
        )}
      </For>
    </CardPanel>
  );
}

function CreepCards(props: Props) {
  return (
    <CardPanel title="Creep card">
      <For each={props.content.creep_cards}>
        {(card) => (
          <CardRow
            name={card.name}
            line={`${card.cost_gas} gas`}
            selected={props.draft.creep_card === card.id}
            abilities={<Abilities abilities={card.abilities} faction="zerg" />}
          >
            <Choice
              name={card.name}
              chosen={props.draft.creep_card === card.id}
              onToggle={(chosen) => props.onChange({ creep_card: chosen ? card.id : null })}
            />
          </CardRow>
        )}
      </For>
    </CardPanel>
  );
}

function CardPanel(props: { title: string; count?: number; children: JSX.Element }) {
  return (
    <Panel
      head={
        <h2 class="h2 text-lg">
          {props.title}
          <Show when={props.count !== undefined}>
            <span class="tl text-sm"> · {props.count}</span>
          </Show>
        </h2>
      }
    >
      <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">{props.children}</div>
    </Panel>
  );
}

function CardRow(props: {
  name: string;
  line: string;
  selected: boolean;
  abilities: JSX.Element;
  children: JSX.Element;
}) {
  return (
    <div class={["fr row flex-wrap !gap-2.5 py-2", { "is-sel": props.selected }]}>
      <div class="flex min-w-0 flex-1 flex-col leading-tight max-md:basis-full">
        <span class="rt text-base">{props.name}</span>
        <span class="tl text-[13px]">{props.line}</span>
        {props.abilities}
      </div>
      {props.children}
    </div>
  );
}

function Choice(props: { name: string; chosen: boolean; onToggle: (chosen: boolean) => void }) {
  return (
    <Button size="small" onClick={() => props.onToggle(!props.chosen)}>
      {props.chosen ? "Remove" : "Choose"}
      <span class="sr-only"> {props.name}</span>
    </Button>
  );
}
