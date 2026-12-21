// One option of a decision: the first click arms it, the second sends it.
import { Show } from "solid-js";
import { ChipButton } from "../../ui/ChipButton";
import { InfoPopover } from "../../ui/InfoPopover";
import { CardInfo } from "../CardInfo";
import { missionChip } from "../view-model";
import type { Play } from "./play-state";
import type { PromptOption } from "./prompt";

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
