// The tooltip by the cursor: a beat after the pointer rests on a Unit or on terrain, never over
// the Unit whose ring is open, never while a grip runs.
import { createEffect, createMemo, createSignal, For, Show } from "solid-js";
import { settings } from "../../data/settings";
import type { UnitModel } from "../view-model";
import type { BoardModel } from "./board-state";
import { terrainTooltipOf, tooltipOf } from "./highlight";

const offset_px = 14;

export function Tooltip(props: {
  board: BoardModel;
  unitModel: (id: number) => UnitModel | undefined;
}) {
  const terrain = createMemo(
    () => {
      const at = props.board.pointer();
      // A Unit covers the terrain it stands on.
      return at === null || props.board.unitAt(at) !== null ? null : props.board.terrainAt(at);
    },
    {
      equals: (a, b) =>
        a?.kind === b?.kind && a?.size === b?.size && a?.effective_size === b?.effective_size,
    },
  );
  const [rested, setRested] = createSignal(false);
  // Something new under the pointer, or a new selection, waits the delay again.
  createEffect(
    () => [props.board.hovered(), props.board.selected(), terrain()] as const,
    ([unit, , piece]) => {
      setRested(false);
      if (unit === null && piece === null) return;
      const timer = setTimeout(() => setRested(true), settings().video.hover_delay_ms);
      return () => clearTimeout(timer);
    },
  );
  const linesOf = (): string[] | null => {
    const id = props.board.hovered();
    if (id === null) {
      const piece = terrain();
      return piece === null ? null : terrainTooltipOf(piece);
    }
    const unit = props.board.selected() === id ? undefined : props.unitModel(id);
    return unit === undefined ? null : tooltipOf(unit, settings().video.hover_data);
  };
  const tip = createMemo(() => {
    const at = props.board.pointer();
    if (!rested() || at === null || props.board.gripping()) return null;
    const lines = linesOf();
    return lines === null ? null : { at, lines };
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
