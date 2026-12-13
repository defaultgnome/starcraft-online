// A decision of yours answered without the board: the question, and its options to arm and fire.
import { For, Show } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { ChipButton } from "../../ui/ChipButton";
import type { Play } from "./play-state";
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
    <div class="flex min-w-0 flex-col gap-2">
      <p class="t0 text-sm font-semibold">
        {promptTitle(props.decision, props.content, props.view)}
      </p>
      <div class="flex max-h-44 flex-wrap gap-2.5 overflow-y-auto p-0.5 empty:hidden">
        <For each={options()} keyed={false}>
          {(option, at) => {
            const target = () => ({ kind: "option", option: at }) as const;
            return (
              <div
                class="contents"
                onPointerEnter={() => props.play.hover(at)}
                onPointerLeave={() => props.play.hover(null)}
                onFocusIn={() => props.play.hover(at)}
                onFocusOut={() => props.play.hover(null)}
              >
                <ChipButton
                  variant="detail"
                  pressed={props.play.armed(target())}
                  title={props.play.ready(target()) ? "Click again to choose" : undefined}
                  onClick={() => props.play.fire(target())}
                >
                  <span class="block">
                    {option().label}
                    {props.play.ready(target()) ? " ✓" : ""}
                  </span>
                  <Show when={option().detail}>
                    {(detail) => <span class="tl block text-xs font-normal">{detail()}</span>}
                  </Show>
                </ChipButton>
              </div>
            );
          }}
        </For>
      </div>
    </div>
  );
}
