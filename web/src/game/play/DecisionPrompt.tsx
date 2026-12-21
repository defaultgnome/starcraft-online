// A decision of yours answered without the board: the question, and its options to arm and fire,
// each framed in the Colour of the player it stands for or who brought its card.
import { For } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import type { Play } from "./play-state";
import { OptionButton } from "./OptionButton";
import { optionsOf, promptTitle } from "./prompt";

export function DecisionPrompt(props: {
  decision: Decision;
  view: GameView;
  content: ContentData;
  names: [string, string];
  play: Play;
}) {
  const options = () => optionsOf(props.decision, props.names, props.content, props.view);
  return (
    <div class="flex min-w-0 flex-col gap-3 text-center">
      <p class="t0 text-xl font-semibold">
        {promptTitle(props.decision, props.content, props.view)}
      </p>
      <div class="flex flex-wrap items-stretch justify-center gap-4 p-2 empty:hidden">
        <For each={options()} keyed={false}>
          {(option, at) => <OptionButton option={option()} at={at} play={props.play} />}
        </For>
      </div>
    </div>
  );
}
