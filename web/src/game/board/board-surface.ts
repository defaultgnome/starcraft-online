// The canvas as a surface: its size, its redraws, and the pointer moves waiting for a frame.
import { createEffect } from "solid-js";
import { sizeBackingStore, watchRatio, watchSize } from "../../canvas-element";
import { type BoardPalette, readBoardPalette } from "./board-palette";
import type { BoardModel } from "./board-state";
import { floatRunning } from "./damage";
import { drawBoard } from "./draw-board";
import type { Pointer } from "./gestures";
import { glideRunning } from "./glide";
import { createUnitImages } from "./unit-image-cache";
import { unitImageUrl } from "./unit-images";

export function createBoardSurface(board: () => BoardModel) {
  let canvas: HTMLCanvasElement | undefined;
  const size = { width: 0, height: 0 };
  /** The newest move of each pointer, handed on once per frame: each may ask the engine. */
  const moves = new Map<number, Pointer>();

  const flushMoves = () => {
    for (const pointer of moves.values()) board().gesture({ kind: "move", pointer });
    moves.clear();
  };
  const painter = createPainter(board, {
    canvas: () => canvas,
    size,
    flushMoves,
  });
  createEffect(
    () => [board().scene(), board().camera()],
    () => painter.redraw(),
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
  size: { width: number; height: number };
  flushMoves: () => void;
}

/** Paints at most once per animation frame, and only when something changed. */
function createPainter(board: () => BoardModel, surface: Surface) {
  let palette: BoardPalette | null = null;
  let frame = 0;
  /** The scene, camera, or size changed since the last paint. */
  let dirty = true;
  let stopped = false;
  // An image that arrives after the board left the page paints nothing.
  const images = createUnitImages(unitImageUrl, () => {
    if (!stopped) redraw();
  });

  const paint = () => {
    const context = surface.canvas()?.getContext("2d");
    if (!context) return;
    dirty = false;
    palette ??= readBoardPalette(document.documentElement);
    const ratio = window.devicePixelRatio;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    const scene = board().scene();
    const now_ms = performance.now();
    drawBoard(context, board().camera(), palette, scene, surface.size, now_ms, images);
    // ponytail: a frame loop while Units glow; throttle it if a profile shows the cost
    const glowing = scene.glow === "pulse" && scene.able.length > 0;
    const floating = scene.marks.floats.some((float) => floatRunning(float, now_ms));
    if (glideRunning(scene.glide, now_ms) || floating || glowing) redraw();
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
    cancel: () => {
      stopped = true;
      cancelAnimationFrame(frame);
    },
  };
}
