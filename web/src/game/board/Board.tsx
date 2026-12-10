// The board canvas: feeds pointers, the wheel and keys to the model and shows its surface.
import { createEffect, createSignal, For, onSettled, Show } from "solid-js";
import { byId } from "../../data/ids";
import { settings } from "../../data/settings";
import { zoomAt } from "../../maps/page/viewport";
import { IconButton } from "../../ui/IconButton";
import { createBoardKeys } from "./board-keys";
import type { BoardModel } from "./board-state";
import { createBoardSurface } from "./board-surface";
import { boardCursor } from "./cursor";
import { glowOf, tooltipOf } from "./highlight";
import { left_button, middle_button, type Pointer, type ScreenPoint } from "./gestures";

const zoom_step = 1.15;

export function Board(props: { board: BoardModel }) {
  const surface = createBoardSurface(() => props.board);
  const cursor = createCursor(() => props.board);
  const keys = createBoardKeys({
    onSpace: cursor.setSpaceHeld,
    abort: () => {
      surface.dropMoves();
      props.board.gesture({ kind: "abort" });
    },
    fit: () => props.board.fit(),
    spaceTap: () => props.board.spaceTap(),
  });

  onSettled(() => {
    const element = surface.element();
    if (element === undefined) return;
    const stopSurface = surface.watch(element);
    const stopKeys = keys.listen();
    const stopWheel = zoomOnWheel(element, props.board);
    return () => {
      stopWheel();
      stopKeys();
      stopSurface();
    };
  });

  const pointerOf = (event: PointerEvent): Pointer => ({
    id: event.pointerId,
    screen: screenOf(event.currentTarget as Element, event),
    time: event.timeStamp,
    // Space plus drag pans, like the middle button.
    button: keys.spaceHeld() && event.button === left_button ? middle_button : event.button,
    type:
      event.pointerType === "touch" || event.pointerType === "pen" ? event.pointerType : "mouse",
  });
  const cancel = (event: PointerEvent) => {
    cursor.hoverAt(null);
    surface.dropMove(event.pointerId);
    props.board.gesture({ kind: "cancel", id: event.pointerId });
  };

  return (
    <div class="absolute inset-0">
      <canvas
        ref={surface.canvasRef}
        tabindex="0"
        class={[
          "block size-full touch-none select-none [-webkit-touch-callout:none]",
          "outline-(--ehi) outline-offset-[-2px] focus-visible:outline-2",
        ]}
        style={{ cursor: cursor.value() }}
        aria-label="Battlefield board"
        onPointerDown={(event) => {
          event.currentTarget.setPointerCapture(event.pointerId);
          keys.notePointer();
          surface.flushMoves();
          props.board.gesture({ kind: "down", pointer: pointerOf(event) });
        }}
        onPointerMove={(event) => {
          const pointer = pointerOf(event);
          cursor.hoverAt(
            pointer.type === "mouse" && !props.board.gripping() ? pointer.screen : null,
          );
          surface.queueMove(pointer);
        }}
        onPointerLeave={() => cursor.hoverAt(null)}
        onPointerUp={(event) => {
          surface.flushMoves();
          props.board.gesture({ kind: "up", pointer: pointerOf(event) });
        }}
        onPointerCancel={cancel}
        onLostPointerCapture={cancel}
        onContextMenu={(event) => event.preventDefault()}
      />
      <span class="p2 hidden" ref={surface.probeRef} />
      <Overlays board={props.board} />
      <Tooltip board={props.board} at={cursor.at} />
    </div>
  );
}

function Overlays(props: { board: BoardModel }) {
  useGlow(() => props.board);
  return (
    <>
      <IconButton
        icon="fit"
        label="Fit the battlefield (F)"
        class="!absolute top-4 right-4"
        onClick={() => props.board.fit()}
      />
      <p
        role="status"
        class="text-bad pointer-events-none absolute bottom-4 left-6 text-xs empty:hidden"
      >
        {props.board.failure()}
      </p>
    </>
  );
}

/** The wheel zooms the board; non-passive, or the page would scroll with it. */
function zoomOnWheel(element: HTMLElement, board: BoardModel): () => void {
  const onWheel = (event: WheelEvent) => {
    event.preventDefault();
    const at = screenOf(element, event);
    const factor = event.deltaY < 0 ? zoom_step : 1 / zoom_step;
    board.setCamera((camera) => zoomAt(camera, at.x, at.y, factor));
  };
  element.addEventListener("wheel", onWheel, { passive: false });
  return () => element.removeEventListener("wheel", onWheel);
}

/** The glow of Units that may act: still when effects are off or motion is reduced. */
function useGlow(board: () => BoardModel) {
  createEffect(
    () => glowOf(settings().video.effects, reducedMotion()),
    (glow) => board().setGlow(glow),
  );
}

function reducedMotion(): boolean {
  return (
    document.documentElement.hasAttribute("data-reduced-motion") ||
    matchMedia("(prefers-reduced-motion: reduce)").matches
  );
}

/** By the cursor, a beat after it rests on a Unit; never over the Unit whose ring is open. */
function Tooltip(props: { board: BoardModel; at: () => ScreenPoint | null }) {
  const [shown, setShown] = createSignal<number | null>(null);
  createEffect(
    () => props.board.hovered(),
    (id) => {
      setShown(null);
      if (id === null) return;
      const timer = setTimeout(() => setShown(id), settings().video.hover_delay_ms);
      return () => clearTimeout(timer);
    },
  );
  const lines = () => {
    const id = shown();
    const spot = props.at();
    const unit = id === null ? undefined : byId(props.board.scene().view.units, id);
    if (unit === undefined || spot === null || props.board.gripping()) return null;
    if (props.board.selected() === unit.id) return null;
    const scene = props.board.scene();
    return {
      spot,
      lines: tooltipOf(unit, scene.name(unit), scene.view, settings().video.hover_data),
    };
  };
  return (
    <Show when={lines()}>
      {(tip) => (
        <div
          role="tooltip"
          class={[
            "panel pointer-events-none absolute z-20 flex w-max flex-col",
            "px-2 py-1 text-xs whitespace-nowrap",
          ]}
          style={{
            left: `${tip().spot.x + 14}px`,
            top: `${tip().spot.y + 14}px`,
            // Near the right edge it opens to the left of the cursor.
            transform:
              tip().spot.x > props.board.size().width - 140 ? "translateX(-130%)" : undefined,
          }}
        >
          <For each={tip().lines} keyed={false}>
            {(line, index) => <span class={index === 0 ? "rt" : "tl"}>{line()}</span>}
          </For>
        </div>
      )}
    </Show>
  );
}

/** The canvas's mouse cursor, from Space, the running grip and what is under the pointer. */
function createCursor(board: () => BoardModel) {
  const [space_held, setSpaceHeld] = createSignal(false);
  const [over, setOver] = createSignal<"draggable" | "model" | null>(null);
  const [at, setAt] = createSignal<ScreenPoint | null>(null);
  return {
    setSpaceHeld,
    at,
    hoverAt: (screen: ScreenPoint | null) => {
      setAt(screen);
      setOver(screen && board().hover(screen));
      board().setHovered(screen && board().unitAt(screen));
    },
    value: () =>
      boardCursor({ space_held: space_held(), gripping: board().gripping(), over: over() }),
  };
}

function screenOf(element: Element, event: MouseEvent): { x: number; y: number } {
  const rect = element.getBoundingClientRect();
  return { x: event.clientX - rect.left, y: event.clientY - rect.top };
}
