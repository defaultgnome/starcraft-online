// The board canvas: feeds pointers, the wheel and keys to the model and shows its surface.
import { createEffect, createSignal, onCleanup, onSettled } from "solid-js";
import { settings } from "../../data/settings";
import { zoomAt } from "../../maps/page/viewport";
import { IconButton } from "../../ui/IconButton";
import { createBoardKeys } from "./board-keys";
import type { BoardModel } from "./board-state";
import { createBoardSurface } from "./board-surface";
import { boardCursor } from "./cursor";
import { glowOf } from "./highlight";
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

  rehitOnCamera(props.board, cursor.hoverAt);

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

/** The camera moved under a resting pointer: what it is over changed. */
function rehitOnCamera(board: BoardModel, hoverAt: (at: ScreenPoint | null) => void) {
  createEffect(
    () => board.camera(),
    () => hoverAt(board.pointer()),
    { defer: true },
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

/** The glow of Units that may act: still unless effects are full and motion is not reduced. */
function useGlow(board: () => BoardModel) {
  const query = matchMedia("(prefers-reduced-motion: reduce)");
  const [system, setSystem] = createSignal(query.matches);
  const changed = () => setSystem(query.matches);
  query.addEventListener("change", changed);
  onCleanup(() => query.removeEventListener("change", changed));
  createEffect(
    () => glowOf(settings().video.effects, system() || settings().reduced_motion),
    (glow) => board().setGlow(glow),
  );
}

/** The canvas's mouse cursor, from Space, the running grip and what is under the pointer. */
function createCursor(board: () => BoardModel) {
  const [space_held, setSpaceHeld] = createSignal(false);
  const [over, setOver] = createSignal<"draggable" | "model" | null>(null);
  return {
    setSpaceHeld,
    hoverAt: (screen: ScreenPoint | null) => {
      board().setPointer(screen);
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
