import { createSignal, For, Show } from "solid-js";
import type { ListInput } from "../../gen/api";
import type { ContentData, DeploymentCard, MissionCard } from "../../gen/data";
import { Dialog } from "../../ui/Dialog";
import { SCALE_NAMES } from "../../ui/values";
import { AddRemove } from "./AddRemove";
import { CatalogPanel, SectionHead } from "./CatalogPanel";
import { matches } from "./catalog";
import { chosenScale, draft_cards_per_kind, shown, toggleCard } from "./list-limits";

/** Rules 9.2: 2 Mission and 2 Deployment Cards. A scale list is offered its own scale's cards. */
export function PreGameStep(props: {
  content: ContentData;
  draft: ListInput;
  onChange: (patch: Partial<ListInput>) => void;
}) {
  const note = (chosen: readonly unknown[]) =>
    `Choose ${draft_cards_per_kind} · ${chosen.length}/${draft_cards_per_kind}`;
  // A Custom list's cards share one scale: the first card chosen sets it.
  const scale = () =>
    chosenScale(props.content.mission_cards, props.draft.mission_cards) ??
    chosenScale(props.content.deployment_cards, props.draft.deployment_cards);
  const missions = () =>
    shown(props.content.mission_cards, props.draft.limits, scale(), props.draft.mission_cards);
  const deployments = () =>
    shown(
      props.content.deployment_cards,
      props.draft.limits,
      scale(),
      props.draft.deployment_cards,
    );
  const [mission, setMission] = createSignal<MissionCard | null>(null);
  const [deployment, setDeployment] = createSignal<DeploymentCard | null>(null);
  return (
    <CatalogPanel title="Pre-game cards">
      {(search) => (
        <>
          <MissionDetails card={mission()} onClose={() => setMission(null)} />
          <DeploymentDetails card={deployment()} onClose={() => setDeployment(null)} />
          <SectionHead title="Mission cards" note={note(props.draft.mission_cards)} />
          <For each={missions().filter((card) => matches(card.name, search()))}>
            {(card) => (
              <Pick
                name={card.name}
                line={missionLine(card)}
                chosen={props.draft.mission_cards.includes(card.id)}
                full={props.draft.mission_cards.length >= draft_cards_per_kind}
                onShow={() => setMission(card)}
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
                onShow={() => setDeployment(card)}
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

function missionLine(card: MissionCard): string {
  const supply = `${card.starting_supply}+${card.supply_escalation} supply`;
  return `${SCALE_NAMES[card.engagement_scale]} · ${card.game_length_rounds} rounds · ${supply}`;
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
  onShow: () => void;
  onToggle: () => void;
}) {
  return (
    <div class={["fr row py-2", { "is-sel": props.chosen }]}>
      <button
        type="button"
        class="flex min-w-0 flex-1 flex-col text-left leading-tight"
        aria-label={`${props.name} details`}
        onClick={() => props.onShow()}
      >
        <span class="rt text-base">{props.name}</span>
        <span class="tl text-[13px]">{props.line}</span>
      </button>
      <AddRemove
        name={props.name}
        chosen={props.chosen}
        full={props.full}
        onToggle={() => props.onToggle()}
      />
    </div>
  );
}

/** A Mission Card's rules text. */
function MissionDetails(props: { card: MissionCard | null; onClose: () => void }) {
  return (
    <Dialog open={props.card !== null} onClose={props.onClose} title={props.card?.name ?? ""}>
      <Show when={props.card}>
        {(card) => (
          <div class="t1 flex flex-col gap-3 text-sm">
            <p>{card().parameters_text}</p>
            <p>{card().scoring_text}</p>
            <Show when={card().additional_text}>
              <p>{card().additional_text}</p>
            </Show>
          </div>
        )}
      </Show>
    </Dialog>
  );
}

/** A Deployment Card's printed image. */
function DeploymentDetails(props: { card: DeploymentCard | null; onClose: () => void }) {
  return (
    <Dialog open={props.card !== null} onClose={props.onClose} title={props.card?.name ?? ""}>
      <Show when={props.card}>
        {(card) => (
          <img
            class="w-full"
            src={`/deployment-cards/${card().id}.png`}
            alt={`${card().name} deployment card`}
          />
        )}
      </Show>
    </Dialog>
  );
}
