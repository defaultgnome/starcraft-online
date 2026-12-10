// The board canvas: feeds pointers, the wheel and keys to the model and shows its surface.
import type { JSX } from "@solidjs/web";
import { createSignal, onSettled } from "solid-js";
import { zoomAt } from "../../maps/page/viewport";
import { IconButton } from "../../ui/IconButton";
import { createBoardKeys } from "./board-keys";
import type { BoardModel } from "./board-state";
import { createBoardSurface } from "./board-surface";
import { boardCursor } from "./cursor";
import { left_button, middle_button, type Pointer, type ScreenPoint } from "./gestures";

const zoom_step = 1.15;

export function Board(props: {
  board: BoardModel;
  /** Over the canvas, in its CSS px: what the board's model anchors, like the action ring. */
  children?: JSX.Element;
}) {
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
    // Non-passive, or the page would scroll while the wheel zooms.
    const onWheel = (event: WheelEvent) => {
      event.preventDefault();
      const at = screenOf(element, event);
      const factor = event.deltaY < 0 ? zoom_step : 1 / zoom_step;
      props.board.setCamera((camera) => zoomAt(camera, at.x, at.y, factor));
    };
    element.addEventListener("wheel", onWheel, { passive: false });
    return () => {
      element.removeEventListener("wheel", onWheel);
      stopKeys();
      stopSurface();
    };
  });

  const pointerOf = (event: PointerEvent): Pointer => ({
    id: event.pointerId,
    screen: screenOf(event.currentTarget as Element, event),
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
          if (pointer.type === "mouse" && !props.board.gripping()) cursor.hoverAt(pointer.screen);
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
      {props.children}
    </div>
  );
}

function Overlays(props: { board: BoardModel }) {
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

/** The canvas's mouse cursor, from Space, the running grip and what is under the pointer. */
function createCursor(board: () => BoardModel) {
  const [space_held, setSpaceHeld] = createSignal(false);
  const [over, setOver] = createSignal<"draggable" | "model" | null>(null);
  return {
    setSpaceHeld,
    hoverAt: (screen: ScreenPoint | null) => setOver(screen && board().hover(screen)),
    value: () =>
      boardCursor({ space_held: space_held(), gripping: board().gripping(), over: over() }),
  };
}

function screenOf(element: Element, event: MouseEvent): { x: number; y: number } {
  const rect = element.getBoundingClientRect();
  return { x: event.clientX - rect.left, y: event.clientY - rect.top };
}
