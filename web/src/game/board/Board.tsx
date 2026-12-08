// The board canvas: sizes itself, feeds pointers to the model's gestures, and redraws on change.
import { createEffect, onSettled } from "solid-js";
import { zoomAt } from "../../maps/page/viewport";
import { faction } from "../../theme";
import { IconButton } from "../../ui/IconButton";
import { type BoardPalette, readBoardPalette } from "./board-palette";
import type { BoardModel } from "./board-state";
import { drawBoard } from "./draw-board";
import type { Pointer } from "./gestures";

const zoom_step = 1.15;
const middle_button = 1;
/** Settings has no binding for fit. */
const fit_key = "KeyF";

export function Board(props: { board: BoardModel }) {
  let canvas: HTMLCanvasElement | undefined;
  let probe: HTMLSpanElement | undefined;
  let palette: BoardPalette | null = null;
  let frame = 0;
  let space_held = false;
  const size = { width: 0, height: 0 };
  /** The newest move of each pointer, handed on once per frame: each may ask the engine. */
  const moves = new Map<number, Pointer>();

  const flushMoves = () => {
    for (const pointer of moves.values()) props.board.gesture({ kind: "move", pointer });
    moves.clear();
  };
  const paint = () => {
    const context = canvas?.getContext("2d");
    if (!context || probe === undefined) return;
    palette ??= readBoardPalette(document.documentElement, probe);
    const ratio = window.devicePixelRatio;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    drawBoard(context, props.board.camera(), palette, props.board.scene(), size);
  };
  const requestDraw = () => {
    if (frame !== 0) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      // A move changes the model, whose effect below asks for the next frame.
      flushMoves();
      paint();
    });
  };
  createEffect(
    () => [props.board.scene(), props.board.camera()],
    () => requestDraw(),
  );
  createEffect(
    () => faction(), // the theme class changes with the faction: read the tokens again
    () => {
      palette = null;
      requestDraw();
    },
  );

  const resize = (width: number, height: number) => {
    if (canvas === undefined) return;
    const ratio = window.devicePixelRatio;
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
    size.width = width;
    size.height = height;
    props.board.resize(width, height);
    requestDraw();
  };

  const onKeyDown = (event: KeyboardEvent) => {
    if (event.code === "Escape") {
      moves.clear();
      props.board.gesture({ kind: "abort" });
      return;
    }
    if (!onBoard(event)) return;
    if (event.code === "Space") {
      space_held = true;
      event.preventDefault();
    }
    if (event.code === fit_key) props.board.fit();
  };
  const onKeyUp = (event: KeyboardEvent) => {
    if (event.code === "Space") space_held = false;
  };
  // A key released while the window had no focus never reaches keyup.
  const onBlur = () => {
    space_held = false;
  };

  onSettled(() => {
    const element = canvas;
    if (element === undefined) return;
    const observer = new ResizeObserver(([entry]) => {
      if (entry !== undefined) resize(entry.contentRect.width, entry.contentRect.height);
    });
    observer.observe(element);
    // Non-passive, or the page would scroll while the wheel zooms.
    const onWheel = (event: WheelEvent) => {
      event.preventDefault();
      const at = screenOf(element, event);
      const factor = event.deltaY < 0 ? zoom_step : 1 / zoom_step;
      props.board.setCamera((camera) => zoomAt(camera, at.x, at.y, factor));
    };
    element.addEventListener("wheel", onWheel, { passive: false });
    // A zoom or a move to another screen changes the pixel ratio: resize the backing store.
    let ratio_query: MediaQueryList | null = null;
    const onRatioChange = () => {
      resize(size.width, size.height);
      watchRatio();
    };
    const watchRatio = () => {
      ratio_query = matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
      ratio_query.addEventListener("change", onRatioChange, { once: true });
    };
    watchRatio();
    window.addEventListener("keydown", onKeyDown);
    window.addEventListener("keyup", onKeyUp);
    window.addEventListener("blur", onBlur);
    return () => {
      observer.disconnect();
      element.removeEventListener("wheel", onWheel);
      window.removeEventListener("keydown", onKeyDown);
      window.removeEventListener("keyup", onKeyUp);
      window.removeEventListener("blur", onBlur);
      ratio_query?.removeEventListener("change", onRatioChange);
      cancelAnimationFrame(frame);
    };
  });

  const pointerOf = (event: PointerEvent): Pointer => ({
    id: event.pointerId,
    screen: screenOf(event.currentTarget as Element, event),
    // Space plus drag pans, like the middle button.
    button: space_held && event.button === 0 ? middle_button : event.button,
    type:
      event.pointerType === "touch" || event.pointerType === "pen" ? event.pointerType : "mouse",
  });
  const cancel = (event: PointerEvent) => {
    moves.delete(event.pointerId);
    props.board.gesture({ kind: "cancel", id: event.pointerId });
  };

  return (
    <div class="absolute inset-0">
      <canvas
        ref={(element) => {
          canvas = element;
        }}
        class="block size-full touch-none"
        aria-label="Battlefield board"
        onPointerDown={(event) => {
          event.currentTarget.setPointerCapture(event.pointerId);
          flushMoves();
          props.board.gesture({ kind: "down", pointer: pointerOf(event) });
        }}
        onPointerMove={(event) => {
          moves.set(event.pointerId, pointerOf(event));
          requestDraw();
        }}
        onPointerUp={(event) => {
          flushMoves();
          props.board.gesture({ kind: "up", pointer: pointerOf(event) });
        }}
        onPointerCancel={cancel}
        onLostPointerCapture={cancel}
        onContextMenu={(event) => event.preventDefault()}
      />
      <span
        class="p2 hidden"
        ref={(element) => {
          probe = element;
        }}
      />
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

/** A key meant for the board: from inside it or from nowhere, unmodified, and not typing. */
function onBoard(event: KeyboardEvent): boolean {
  if (event.metaKey || event.ctrlKey || event.altKey) return false;
  const target = event.target instanceof Element ? event.target : null;
  if (target === document.body) return true;
  if (target?.closest("input, textarea, select, button, [contenteditable]")) return false;
  return !!target?.closest("[data-board]");
}

function screenOf(element: Element, event: MouseEvent): { x: number; y: number } {
  const rect = element.getBoundingClientRect();
  return { x: event.clientX - rect.left, y: event.clientY - rect.top };
}
