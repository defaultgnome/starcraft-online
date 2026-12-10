// The dice over the board's corner: they tumble, then show what was rolled. A tap skips.
import { For, Show } from "solid-js";
import type { Feedback } from "./feedback";
import { type Roll, rollLabel, succeeds } from "./rolls";

export function DiceTray(props: { feedback: Feedback; names: [string, string] }) {
  const head = () => props.feedback.tray().queue[0];
  const shown = () => props.feedback.tray().settled.length > 0 || head() !== undefined;
  const row = (roll: Roll, tumbling: () => boolean) => (
    <span class="block">
      <span class="cap td block !text-[10px]">
        {roll.player === null ? "" : `${props.names[roll.player]} · `}
        {rollLabel(roll.purpose)}
        {roll.target_number === null ? "" : ` ${roll.target_number}+`}
      </span>
      <span class="flex flex-wrap gap-1">
        <For each={roll.results} keyed={false}>
          {(result, at) => (
            <Die
              face={tumbling() ? 1 + ((props.feedback.tick() + at * 5) % 6) : result()}
              target_number={tumbling() ? null : roll.target_number}
            />
          )}
        </For>
      </span>
    </span>
  );
  return (
    <Show when={shown()}>
      <button
        type="button"
        class={[
          // Reversed, so the box stays scrolled to the newest roll, the one tumbling.
          "panel !absolute right-4 bottom-4 z-10 flex max-h-1/2 max-w-64 flex-col-reverse",
          "overflow-y-auto px-3 py-2 text-left",
          { "!cursor-default": !props.feedback.tumbling() },
        ]}
        title={props.feedback.tumbling() ? "Skip the roll" : undefined}
        onClick={() => props.feedback.settle()}
      >
        <span class="block shrink-0 space-y-1.5">
          <For each={props.feedback.tray().settled}>{(roll) => row(roll, () => false)}</For>
          <Show when={head()} keyed>
            {(roll) => row(roll, props.feedback.tumbling)}
          </Show>
        </span>
      </button>
    </Show>
  );
}

function Die(props: { face: number; target_number: number | null }) {
  const verdict = () => {
    if (props.target_number === null) return "t0";
    return succeeds(props.face, props.target_number) ? "text-ok" : "text-bad opacity-60";
  };
  return (
    <span class={["flex size-6 items-center justify-center border text-sm font-bold", verdict()]}>
      {props.face}
    </span>
  );
}
