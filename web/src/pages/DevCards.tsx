// The product lead checks the content data here, with the in-game card components (ARCHITECTURE
// §6.1). `?v=<rules version>` picks the version; without it, the server's.
import { useLocation } from "@solidjs/router";
import { For } from "solid-js";
import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import { ApiError } from "../data/errors";
import { CardsView } from "../game/CardsView";
import { UnitRow } from "../game/UnitsView";
import { allCardModels, allUnitModels } from "../game/view-model";
import type { ContentData, DeploymentCard, MissionCard } from "../gen/data";
import { useTitle } from "../shell/title";
import { ErrorState } from "../ui/states";

export default function DevCards() {
  useTitle("Card preview");
  const location = useLocation();
  const asked = () => new URLSearchParams(location.search).get("v");
  const content = useContentData(asked);
  const unknown = () => content.error instanceof ApiError && content.error.status === 404;
  return (
    <main class="flex flex-col gap-4 p-4 md:px-16 md:py-10">
      {unknown() ? (
        <ErrorState message={`There is no content data for rules version "${asked()}".`} />
      ) : (
        <Async query={content}>{(data) => <Preview data={data()} />}</Async>
      )}
    </main>
  );
}

function Preview(props: { data: ContentData }) {
  return (
    <>
      <h1 class="h1 text-3xl">Cards · rules version {props.data.rules_version}</h1>
      <div class="flex max-w-xl flex-col gap-2">
        <h2 class="cap t1">Units {props.data.units.length}</h2>
        <For each={allUnitModels(props.data)}>{(unit) => <UnitRow unit={unit} />}</For>
        <CardsView cards={allCardModels(props.data)} />
        <h2 class="cap t1">Mission cards {props.data.mission_cards.length}</h2>
        <For each={props.data.mission_cards}>{(card) => <MissionRow card={card} />}</For>
        <h2 class="cap t1">Deployment cards {props.data.deployment_cards.length}</h2>
        <For each={props.data.deployment_cards}>{(card) => <DeploymentRow card={card} />}</For>
      </div>
    </>
  );
}

function MissionRow(props: { card: MissionCard }) {
  return (
    <div class="fr flex flex-none flex-col gap-1 px-3 pt-2.5 pb-3">
      <span class="rt x text-xs">{props.card.name}</span>
      <span class="tl text-[11px]">{props.card.parameters_text}</span>
      <span class="tl text-[11px]">{props.card.scoring_text}</span>
    </div>
  );
}

function DeploymentRow(props: { card: DeploymentCard }) {
  return (
    <div class="fr flex flex-none flex-col gap-1 px-3 pt-2.5 pb-3">
      <span class="rt x text-xs">{props.card.name}</span>
      <span class="tl text-[11px]">
        {props.card.battlefield_width_inches}" × {props.card.battlefield_height_inches}"
      </span>
    </div>
  );
}
