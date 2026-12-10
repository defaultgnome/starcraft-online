// The selected Unit's Actions, and the way to the previous and next Unit (Q/R).
import { For } from "solid-js";
import { ChipButton } from "../../ui/ChipButton";
import { IconButton } from "../../ui/IconButton";
import { action_labels, isBuilt } from "./action-words";
import type { Play } from "./play-state";

export function ActionBar(props: {
  play: Play;
  /** The selected Unit's name. */
  unit: string;
}) {
  return (
    <div class="flex min-w-0 flex-col gap-2">
      <div class="flex items-center gap-2">
        <IconButton
          icon="chevron-left"
          label="Previous unit (Q)"
          onClick={() => props.play.cycle(-1)}
        />
        <IconButton
          icon="chevron-right"
          label="Next unit (R)"
          onClick={() => props.play.cycle(1)}
        />
        <p class="t0 min-w-0 text-sm font-semibold">{props.unit}</p>
      </div>
      <div class="flex flex-wrap gap-2.5 p-0.5 empty:hidden">
        <For each={props.play.actions()}>
          {(kind) => {
            const target = () => ({ kind: "action", action: kind }) as const;
            return (
              <ChipButton
                pressed={props.play.armed(target())}
                disabled={!isBuilt(kind)}
                title={
                  !isBuilt(kind)
                    ? "Not built yet"
                    : props.play.ready(target())
                      ? "Click again to send"
                      : undefined
                }
                onClick={() => props.play.fire(target())}
              >
                {action_labels[kind]}
                {props.play.ready(target()) ? " ✓" : ""}
              </ChipButton>
            );
          }}
        </For>
      </div>
    </div>
  );
}
