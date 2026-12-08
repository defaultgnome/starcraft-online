// A decision of yours answered without the board: the question, and its options to stage.
import { For, Show } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { optionsOf, promptTitle } from "./prompt";
import type { Staged } from "./staged";

export function DecisionPrompt(props: {
  decision: Decision;
  view: GameView;
  content: ContentData;
  names: [string, string];
  staged: Staged | null;
  onStage(staged: Staged): void;
}) {
  const options = () => optionsOf(props.decision, props.names, props.content);
  const kind = () => ("draft_pick" in props.decision ? "draft_pick" : "choose");
  const picked = (option: number) =>
    props.staged?.kind === kind() && "option" in props.staged && props.staged.option === option;
  return (
    <div class="flex min-w-0 flex-col gap-2">
      <p class="t0 text-sm font-semibold">
        {promptTitle(props.decision, props.content, props.view)}
      </p>
      <Show when={"reaction_window" in props.decision}>
        <div class="flex">
          <button
            type="button"
            data-option
            class={["fr chip max-md:!h-11", { "is-sel": props.staged?.kind === "pass" }]}
            aria-pressed={props.staged?.kind === "pass" ? "true" : "false"}
            onClick={() => props.onStage({ kind: "pass" })}
          >
            Decline
          </button>
        </div>
      </Show>
      <div class="flex max-h-44 flex-wrap gap-2.5 overflow-y-auto p-0.5">
        <For each={options()} keyed={false}>
          {(option, at) => (
            <button
              type="button"
              data-option
              class={[
                "fr chip !h-auto !min-h-11 max-w-72 py-1.5 text-left",
                { "is-sel": picked(at) },
              ]}
              aria-pressed={picked(at) ? "true" : "false"}
              onClick={() => props.onStage({ kind: kind(), option: at })}
            >
              <span class="block">{option().label}</span>
              <Show when={option().detail}>
                {(detail) => <span class="tl block text-xs font-normal">{detail()}</span>}
              </Show>
            </button>
          )}
        </For>
      </div>
    </div>
  );
}
