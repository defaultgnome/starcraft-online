// The board canvas: feeds pointers, the wheel and keys to the model and shows its surface.
import { onSettled } from "solid-js";
import { zoomAt } from "../../maps/page/viewport";
import { IconButton } from "../../ui/IconButton";
import { createBoardKeys } from "./board-keys";
import type { BoardModel } from "./board-state";
import { createBoardSurface } from "./board-surface";
import { left_button, middle_button, type Pointer } from "./gestures";

const zoom_step = 1.15;

export function Board(props: { board: BoardModel }) {
  const surface = createBoardSurface(() => props.board);
  const keys = createBoardKeys({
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
    surface.dropMove(event.pointerId);
    props.board.gesture({ kind: "cancel", id: event.pointerId });
  };

  return (
    <div class="absolute inset-0">
      <canvas
        ref={surface.canvasRef}
        class="block size-full touch-none"
        aria-label="Battlefield board"
        onPointerDown={(event) => {
          event.currentTarget.setPointerCapture(event.pointerId);
          keys.notePointer();
          surface.flushMoves();
          props.board.gesture({ kind: "down", pointer: pointerOf(event) });
        }}
        onPointerMove={(event) => surface.queueMove(pointerOf(event))}
        onPointerUp={(event) => {
          surface.flushMoves();
          props.board.gesture({ kind: "up", pointer: pointerOf(event) });
        }}
        onPointerCancel={cancel}
        onLostPointerCapture={cancel}
        onContextMenu={(event) => event.preventDefault()}
      />
      <span class="p2 hidden" ref={surface.probeRef} />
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
    </div>
  );
}

function screenOf(element: Element, event: MouseEvent): { x: number; y: number } {
  const rect = element.getBoundingClientRect();
  return { x: event.clientX - rect.left, y: event.clientY - rect.top };
}
