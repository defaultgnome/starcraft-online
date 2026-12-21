// What is written above a target Unit: the roll a Charge needs, or the dice an attack rolls.
import { For, Show } from "solid-js";
import { byId } from "../../data/ids";
import type { GameView } from "../../gen/engine";
import type { BoardModel } from "../board/board-state";
import type { Play } from "./play-state";
import { badgeSpot, ringedModels } from "./ring-layout";

/** `petal_class` as a label: it takes no pointer. */
const badge_class = "fr absolute grid size-10 place-items-center rounded-full";

export function TargetBadges(props: { play: Play; board: BoardModel; view: GameView }) {
  const spotOf = (id: number) => {
    if (props.board.gripping()) return null;
    const models = ringedModels(byId(props.view.units, id)?.models ?? [], null) ?? [];
    return badgeSpot(models, props.board.camera(), props.board.size());
  };
  return (
    // The pick card's entries say the same to a screen reader.
    <div aria-hidden="true" class="pointer-events-none absolute inset-0 z-10">
      <For each={props.play.badges()} keyed={(badge) => badge.unit}>
        {(badge) => (
          <Show when={spotOf(badge().unit)}>
            {(at) => (
              <span
                class={[badge_class, "text-sm font-semibold"]}
                style={{ left: `${at().x - 20}px`, top: `${at().y - 20}px` }}
              >
                {badge().text}
              </span>
            )}
          </Show>
        )}
      </For>
    </div>
  );
}
