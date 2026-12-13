// The canvas as a surface: its size, its redraws, and the pointer moves waiting for a frame.
import { createEffect } from "solid-js";
import { sizeBackingStore, watchRatio, watchSize } from "../../canvas-element";
import { faction } from "../../theme";
import { type BoardPalette, readBoardPalette } from "./board-palette";
import type { BoardModel } from "./board-state";
import { drawBoard } from "./draw-board";
import type { Pointer } from "./gestures";
import { glideRunning } from "./glide";

export function createBoardSurface(board: () => BoardModel) {
  let canvas: HTMLCanvasElement | undefined;
  let probe: HTMLSpanElement | undefined;
  const size = { width: 0, height: 0 };
  /** The newest move of each pointer, handed on once per frame: each may ask the engine. */
  const moves = new Map<number, Pointer>();

  const flushMoves = () => {
    for (const pointer of moves.values()) board().gesture({ kind: "move", pointer });
    moves.clear();
  };
  const painter = createPainter(board, {
    canvas: () => canvas,
    probe: () => probe,
    size,
    flushMoves,
  });
  createEffect(
    () => [board().scene(), board().camera()],
    () => painter.redraw(),
  );
  createEffect(
    () => faction(), // the theme class changes with the faction: read the tokens again
    () => painter.restyle(),
  );
  const resize = (width: number, height: number) => {
    if (canvas === undefined) return;
    sizeBackingStore(canvas, width, height);
    size.width = width;
    size.height = height;
    board().resize(width, height);
    painter.redraw();
  };

  return {
    canvasRef: (element: HTMLCanvasElement) => {
      canvas = element;
    },
    probeRef: (element: HTMLSpanElement) => {
      probe = element;
    },
    element: () => canvas,
    /** Follows the element's size and the pixel ratio until the returned function is called. */
    watch: (element: Element): (() => void) => {
      const stopSize = watchSize(element, resize);
      // A new ratio needs a new backing store.
      const stopRatio = watchRatio(() => resize(size.width, size.height));
      return () => {
        stopSize();
        stopRatio();
        painter.cancel();
      };
    },
    flushMoves,
    queueMove: (pointer: Pointer) => {
      moves.set(pointer.id, pointer);
      painter.requestFrame();
    },
    dropMove: (id: number) => void moves.delete(id),
    dropMoves: () => moves.clear(),
  };
}

interface Surface {
  canvas: () => HTMLCanvasElement | undefined;
  probe: () => HTMLSpanElement | undefined;
  size: { width: number; height: number };
  flushMoves: () => void;
}

/** Paints at most once per animation frame, and only when something changed. */
function createPainter(board: () => BoardModel, surface: Surface) {
  let palette: BoardPalette | null = null;
  let frame = 0;
  /** The scene, camera, size or palette changed since the last paint. */
  let dirty = true;

  const paint = () => {
    const context = surface.canvas()?.getContext("2d");
    const probe = surface.probe();
    if (!context || probe === undefined) return;
    dirty = false;
    palette ??= readBoardPalette(document.documentElement, probe);
    const ratio = window.devicePixelRatio;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    const scene = board().scene();
    const now_ms = performance.now();
    drawBoard(context, board().camera(), palette, scene, surface.size, now_ms);
    // ponytail: a frame loop while Units glow; throttle it if a profile shows the cost
    if (glideRunning(scene.glide, now_ms) || (scene.glow === "pulse" && scene.able.length > 0)) {
      redraw();
    }
  };
  // A declaration: `paint` asks for the next frame of a glide.
  function redraw() {
    dirty = true;
    requestFrame();
  }
  function requestFrame() {
    if (frame !== 0) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      // A move that changes the model makes the surface's effect ask for a painted frame; a hover
      // that changes nothing paints nothing.
      surface.flushMoves();
      if (dirty) paint();
    });
  }

  return {
    redraw,
    requestFrame,
    restyle() {
      palette = null;
      redraw();
    },
    cancel: () => cancelAnimationFrame(frame),
  };
}
