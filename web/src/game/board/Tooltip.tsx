// The Unit tooltip by the cursor: a beat after the pointer rests on a Unit, never over the Unit
// whose ring is open, never while a grip runs.
import { createEffect, createMemo, createSignal, For, Show } from "solid-js";
import { settings } from "../../data/settings";
import type { UnitModel } from "../view-model";
import type { BoardModel } from "./board-state";
import { tooltipOf } from "./highlight";

const offset_px = 14;

export function Tooltip(props: {
  board: BoardModel;
  unitModel: (id: number) => UnitModel | undefined;
}) {
  const [shown, setShown] = createSignal<number | null>(null);
  // A new Unit under the pointer, or a new selection, waits the delay again.
  createEffect(
    () => [props.board.hovered(), props.board.selected()] as const,
    ([id]) => {
      setShown(null);
      if (id === null) return;
      const timer = setTimeout(() => setShown(id), settings().video.hover_delay_ms);
      return () => clearTimeout(timer);
    },
  );
  const tip = createMemo(() => {
    const id = shown();
    const at = props.board.pointer();
    const unit = id === null ? undefined : props.unitModel(id);
    if (unit === undefined || at === null || props.board.gripping()) return null;
    if (props.board.selected() === id) return null;
    return { at, lines: tooltipOf(unit, settings().video.hover_data) };
  });
  let box: HTMLDivElement | undefined;
  // Placed by its measured size: it flips to the other side of the cursor at either edge.
  createEffect(
    () => [tip(), props.board.size()] as const,
    ([found, size]) => {
      if (box === undefined || found === null) return;
      const { offsetWidth: w, offsetHeight: h } = box;
      const { x, y } = found.at;
      box.style.left = `${x + offset_px + w > size.width ? x - offset_px - w : x + offset_px}px`;
      box.style.top = `${y + offset_px + h > size.height ? y - offset_px - h : y + offset_px}px`;
    },
  );
  return (
    <Show when={tip()}>
      {(found) => (
        <div
          ref={(element) => {
            box = element;
          }}
          role="tooltip"
          class={[
            "panel pointer-events-none absolute z-20 flex w-max flex-col",
            "px-2 py-1 text-xs whitespace-nowrap",
          ]}
        >
          <For each={found().lines} keyed={false}>
            {(line, index) => <span class={index === 0 ? "rt" : "tl"}>{line()}</span>}
          </For>
        </div>
      )}
    </Show>
  );
}
