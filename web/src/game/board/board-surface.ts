// The canvas as a surface: its size, its redraws, and the pointer moves waiting for a frame.
import { createEffect } from "solid-js";
import { faction } from "../../theme";
import { type BoardPalette, readBoardPalette } from "./board-palette";
import type { BoardModel } from "./board-state";
import { drawBoard } from "./draw-board";
import type { Pointer } from "./gestures";
import { glideRunning } from "./glide";

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function createBoardSurface(board: () => BoardModel) {
  let canvas: HTMLCanvasElement | undefined;
  let probe: HTMLSpanElement | undefined;
  let palette: BoardPalette | null = null;
  let frame = 0;
  const size = { width: 0, height: 0 };
  /** The newest move of each pointer, handed on once per frame: each may ask the engine. */
  const moves = new Map<number, Pointer>();

  const flushMoves = () => {
    for (const pointer of moves.values()) board().gesture({ kind: "move", pointer });
    moves.clear();
  };
  const paint = () => {
    const context = canvas?.getContext("2d");
    if (!context || probe === undefined) return;
    palette ??= readBoardPalette(document.documentElement, probe);
    const ratio = window.devicePixelRatio;
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    const scene = board().scene();
    const now_ms = performance.now();
    drawBoard(context, board().camera(), palette, scene, size, now_ms);
    if (glideRunning(scene.glide, now_ms)) requestDraw();
  };
  // A declaration: `paint` asks for the next frame of a glide.
  function requestDraw() {
    if (frame !== 0) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      // A move changes the model, whose effect below asks for the next frame.
      flushMoves();
      paint();
    });
  }
  createEffect(
    () => [board().scene(), board().camera()],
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
    board().resize(width, height);
    requestDraw();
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
      // A zoom or a move to another screen changes the ratio: resize the backing store.
      const stopRatio = watchRatio(() => resize(size.width, size.height));
      return () => {
        stopSize();
        stopRatio();
        cancelAnimationFrame(frame);
      };
    },
    flushMoves,
    queueMove: (pointer: Pointer) => {
      moves.set(pointer.id, pointer);
      requestDraw();
    },
    dropMove: (id: number) => void moves.delete(id),
    dropMoves: () => moves.clear(),
  };
}

function watchSize(element: Element, resize: (width: number, height: number) => void) {
  const observer = new ResizeObserver(([entry]) => {
    if (entry !== undefined) resize(entry.contentRect.width, entry.contentRect.height);
  });
  observer.observe(element);
  return () => observer.disconnect();
}

function watchRatio(onChange: () => void): () => void {
  let query: MediaQueryList | null = null;
  const changed = () => {
    onChange();
    watch();
  };
  const watch = () => {
    query = matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
    query.addEventListener("change", changed, { once: true });
  };
  watch();
  return () => query?.removeEventListener("change", changed);
}
