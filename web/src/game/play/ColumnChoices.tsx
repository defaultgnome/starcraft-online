// A choice that is a player's each: the options sit on the board's edge, beside the unit column
// of the player each stands for (option n is seat n). Only where the columns show (from `md`);
// below it the Card asks instead.
import { For } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { columnSide } from "./decision";
import { OptionButton } from "./DecisionPrompt";
import type { Play } from "./play-state";
import { optionsOf, promptTitle } from "./prompt";

export function ColumnChoices(props: {
  decision: Decision;
  view: GameView;
  content: ContentData;
  names: [string, string];
  you?: number | null;
  play: Play;
}) {
  const options = () => optionsOf(props.decision, props.names, props.content, props.view);
  return (
    <fieldset class="pointer-events-none absolute inset-0 hidden md:block">
      <legend class="sr-only">{promptTitle(props.decision, props.content, props.view)}</legend>
      <For each={options()} keyed={false}>
        {(option, seat) => (
          <div
            class={[
              "panel pointer-events-auto absolute top-1/2 -translate-y-1/2 p-3",
              columnSide(seat, props.you) === "left" ? "left-2" : "right-2",
            ]}
          >
            <OptionButton option={option()} at={seat} play={props.play} />
          </div>
        )}
      </For>
    </fieldset>
  );
}
