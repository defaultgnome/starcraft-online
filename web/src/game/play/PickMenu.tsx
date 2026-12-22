// A pick's entries as chips: weapons and targets, Markers, casualties. A second click fires.
import { For, Show } from "solid-js";
import { ChipButton } from "../../ui/ChipButton";
import { type MenuEntry, menuQuiet } from "./menu";
import { asksQuestion } from "./decision";
import type { Play } from "./play-state";

export const quiet_class = "[&:not(:focus-within)]:sr-only";
const row_class = "flex max-h-24 flex-wrap gap-2.5 overflow-y-auto p-0.5";

/**
 * Whether the card holds nothing for the eye: targets are tapped on the board, so their chips only
 * show, as the whole card, while one has the keyboard's focus.
 */
export function cardQuiet(play: Play): boolean {
  const menu = play.menu();
  const decision = play.decision();
  return (
    (decision === null || !asksQuestion(decision)) &&
    menu !== null &&
    menuQuiet(menu) &&
    play.ability() === null &&
    !play.formationShown() &&
    (play.readout() !== null || play.preview().lines.length === 0)
  );
}

/** Target chips are tapped on the board: they show only while one has the keyboard's focus. */
export function rowClassOf(row: readonly MenuEntry[]): string {
  return row[0]?.onBoard ? quiet_class : row_class;
}

export function PickMenu(props: { play: Play }) {
  return (
    <Show when={props.play.menu()}>
      {(menu) => (
        <div class="flex min-w-0 flex-wrap items-center gap-x-5 gap-y-1.5">
          <For each={menu().rows.filter((row) => row.length > 0)} keyed={false}>
            {(row) => (
              <div class={rowClassOf(row())}>
                <For each={row()} keyed={false}>
                  {(entry) => {
                    const target = () => ({ kind: "entry", entry: entry() }) as const;
                    return (
                      <ChipButton
                        pressed={entry().selected}
                        title={props.play.ready(target()) ? "Click again to choose" : undefined}
                        onClick={() => props.play.fire(target())}
                      >
                        {entry().label}
                        {props.play.ready(target()) ? " ✓" : ""}
                      </ChipButton>
                    );
                  }}
                </For>
              </div>
            )}
          </For>
          <p class="tl basis-full text-xs empty:hidden">{menu().note}</p>
        </div>
      )}
    </Show>
  );
}
