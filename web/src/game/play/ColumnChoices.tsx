// A choice that is a player's each: the options sit on the board's edge, beside the unit column
// of the player each stands for (option n is seat n).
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
    <For each={options()} keyed={false}>
      {(option, seat) => (
        <fieldset
          class={[
            "panel pointer-events-auto absolute top-1/2 -translate-y-1/2 p-3",
            columnSide(seat, props.you) === "left" ? "left-2" : "right-2",
          ]}
        >
          <legend class="sr-only">{promptTitle(props.decision, props.content, props.view)}</legend>
          <OptionButton option={option()} at={seat} play={props.play} />
        </fieldset>
      )}
    </For>
  );
}
