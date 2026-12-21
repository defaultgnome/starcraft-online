// A decision of yours answered without the board: the question, and its options to arm and fire,
// each framed in the Colour of the player it stands for or who brought its card.
import { For, Show } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { ChipButton } from "../../ui/ChipButton";
import { InfoPopover } from "../../ui/InfoPopover";
import { CardInfo } from "../CardInfo";
import { missionChip } from "../view-model";
import type { Play } from "./play-state";
import { optionsOf, type PromptOption, promptTitle } from "./prompt";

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

/** One option: the first click arms it, the second sends it. */
export function OptionButton(props: { option: PromptOption; at: number; play: Play }) {
  const target = () => ({ kind: "option", option: props.at }) as const;
  return (
    <div
      class="flex flex-col items-center gap-2"
      onPointerEnter={() => props.play.hover(props.at)}
      onPointerLeave={() => props.play.hover(null)}
      onFocusIn={() => props.play.hover(props.at)}
      onFocusOut={() => props.play.hover(null)}
    >
      <ChipButton
        variant="choice"
        seat={props.option.colour}
        pressed={props.play.armed(target())}
        title={props.play.ready(target()) ? "Click again to choose" : undefined}
        onClick={() => props.play.fire(target())}
      >
        <span class={["block", { "text-(--seat)": !!props.option.colour }]}>
          {props.option.label}
          {props.play.ready(target()) ? " ✓" : ""}
        </span>
        <Show when={props.option.detail}>
          {(detail) => (
            <span class="tl block whitespace-pre-line text-sm font-normal">{detail()}</span>
          )}
        </Show>
      </ChipButton>
      <Show when={props.option.mission}>
        {(mission) => (
          <InfoPopover label={`Mission info: ${mission().name}`} text="Mission info">
            <CardInfo label="Mission" card={missionChip(mission())} />
          </InfoPopover>
        )}
      </Show>
    </div>
  );
}
