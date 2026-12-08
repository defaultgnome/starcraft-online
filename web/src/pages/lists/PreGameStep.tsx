import { For } from "solid-js";
import type { ListInput } from "../../gen/api";
import type { ContentData, DeploymentCard } from "../../gen/data";
import { Checkbox } from "../../ui/Checkbox";
import { SCALE_NAMES } from "../../ui/values";
import { CatalogPanel, SectionHead } from "./CatalogPanel";
import { matches } from "./catalog";
import { draft_cards_per_kind, pickable, toggleCard } from "./list-limits";

/** Rules 9.2: 2 Mission and 2 Deployment Cards. A scale list is offered its own scale's cards. */
export function PreGameStep(props: {
  content: ContentData;
  draft: ListInput;
  onChange: (patch: Partial<ListInput>) => void;
}) {
  const note = (chosen: readonly unknown[]) =>
    `Choose ${draft_cards_per_kind} · ${chosen.length}/${draft_cards_per_kind}`;
  const missions = () => pickable(props.content.mission_cards, props.draft.limits);
  const deployments = () => pickable(props.content.deployment_cards, props.draft.limits);
  return (
    <CatalogPanel title="Pre-game cards">
      {(search) => (
        <>
          <SectionHead title="Mission cards" note={note(props.draft.mission_cards)} />
          <For each={missions().filter((card) => matches(card.name, search()))}>
            {(card) => (
              <Pick
                name={card.name}
                line={`${SCALE_NAMES[card.engagement_scale]} · ${card.game_length_rounds} rounds`}
                chosen={props.draft.mission_cards.includes(card.id)}
                full={props.draft.mission_cards.length >= draft_cards_per_kind}
                onToggle={() =>
                  props.onChange({ mission_cards: toggleCard(props.draft.mission_cards, card.id) })
                }
              />
            )}
          </For>
          <SectionHead title="Deployment cards" note={note(props.draft.deployment_cards)} />
          <For each={deployments().filter((card) => matches(card.name, search()))}>
            {(card) => (
              <Pick
                name={card.name}
                line={deploymentLine(card)}
                chosen={props.draft.deployment_cards.includes(card.id)}
                full={props.draft.deployment_cards.length >= draft_cards_per_kind}
                onToggle={() =>
                  props.onChange({
                    deployment_cards: toggleCard(props.draft.deployment_cards, card.id),
                  })
                }
              />
            )}
          </For>
        </>
      )}
    </CatalogPanel>
  );
}

function deploymentLine(card: DeploymentCard): string {
  const size = `${card.battlefield_width_inches}" × ${card.battlefield_height_inches}"`;
  return `${SCALE_NAMES[card.engagement_scale]} · ${size}`;
}

function Pick(props: {
  name: string;
  line: string;
  chosen: boolean;
  /** No room for another: only taking one back is possible. */
  full: boolean;
  onToggle: () => void;
}) {
  return (
    <div class={["fr row py-2", { "is-sel": props.chosen }]}>
      <Checkbox
        label={props.name}
        checked={props.chosen}
        disabled={props.full && !props.chosen}
        onChange={() => props.onToggle()}
      />
      <div class="flex min-w-0 flex-1 flex-col leading-tight">
        <span class="rt text-base">{props.name}</span>
        <span class="tl text-[13px]">{props.line}</span>
      </div>
    </div>
  );
}
