// The product lead checks the content data here, with the in-game card components (ARCHITECTURE
// §6.1). `?v=<rules version>` picks the version; without it, the server's.
import { useLocation } from "@solidjs/router";
import type { JSX } from "@solidjs/web";
import { For, Show } from "solid-js";
import { Async } from "../data/Async";
import { isVersionName, useContentData } from "../data/content";
import { ApiError } from "../data/errors";
import { CardsView } from "../game/CardsView";
import { UnitInfoHost } from "../game/UnitInfo";
import { UnitRow } from "../game/UnitsView";
import { useEngine } from "../engine/use-engine";
import { allCardModels, allUnitModels } from "../game/view-model";
import type { ContentData, DeploymentCard, MissionCard } from "../gen/data";
import { useTitle } from "../shell/title";
import { ErrorState } from "../ui/states";

export default function DevCards() {
  useTitle("Card preview");
  const location = useLocation();
  const asked = () => new URLSearchParams(location.search).get("v");
  // A version that cannot name a file is never fetched.
  const fetchable = () => {
    const v = asked();
    return v === null || isVersionName(v) ? v : undefined;
  };
  const content = useContentData(() => fetchable() ?? null);
  const unknown = () =>
    fetchable() === undefined ||
    (content.error instanceof ApiError && content.error.status === 404);
  return (
    <main class="flex flex-col gap-4 p-4 md:px-16 md:py-10">
      <Show
        when={unknown()}
        fallback={<Async query={content}>{(data) => <Preview data={data()} />}</Async>}
      >
        <ErrorState message={`There is no content data for rules version "${asked()}".`} />
      </Show>
    </main>
  );
}

function Preview(props: { data: ContentData }) {
  const { engine } = useEngine();
  return (
    <>
      <UnitInfoHost />
      <h1 class="h1 text-3xl">Cards · rules version {props.data.rules_version}</h1>
      <div class="flex max-w-xl flex-col gap-2">
        <h2 class="cap t1">Units {props.data.units.length}</h2>
        <For each={allUnitModels(props.data, engine())}>{(unit) => <UnitRow unit={unit} />}</For>
        <CardsView cards={allCardModels(props.data)} />
        <h2 class="cap t1">Mission cards {props.data.mission_cards.length}</h2>
        <For each={props.data.mission_cards}>
          {(card) => (
            <TextRow name={card.name}>
              {mission_lines(card).map((line) => (
                <span class="tl text-xs">{line}</span>
              ))}
            </TextRow>
          )}
        </For>
        <h2 class="cap t1">Deployment cards {props.data.deployment_cards.length}</h2>
        <For each={props.data.deployment_cards}>
          {(card) => (
            <TextRow name={card.name}>
              <span class="tl text-xs">{size_line(card)}</span>
            </TextRow>
          )}
        </For>
      </div>
    </>
  );
}

const mission_lines = (card: MissionCard) => [card.parameters_text, card.scoring_text];
const size_line = (card: DeploymentCard) =>
  `${card.battlefield_width_inches}" × ${card.battlefield_height_inches}"`;

// The frame of a card row, as `CardsView` draws it.
function TextRow(props: { name: string; children: JSX.Element }) {
  return (
    <div class="fr flex flex-none flex-col gap-1 px-3 pt-2.5 pb-3">
      <span class="rt x text-xs">{props.name}</span>
      {props.children}
    </div>
  );
}
