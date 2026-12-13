// What the page holds about the canvas: the viewport, and the hooks that draw on and point at it.
import { createSignal, flush } from "solid-js";
import type { EditorState } from "../editor/state";
import type { CanvasOverlay } from "./draw";
import type { PointerInput } from "./interaction";
import type { PointerPhase } from "./page-state";
import { fitViewport, type Viewport } from "./viewport";

/** T5 hook: sees every canvas pointer event first; return true to keep it from the editor. */
export type WorldPointerHandler = (phase: PointerPhase, input: PointerInput) => boolean;

const fit_margin_px = 24;

export function createCanvasView(present: () => EditorState) {
  const [view, setView] = createSignal<Viewport>({ scale: 0.1, offset_x: 0, offset_y: 0 });
  const [canvas_size, setCanvasSize] = createSignal({ width: 0, height: 0 });
  let fit_pending = true;

  const fit = () => {
    const size = canvas_size();
    const state = present();
    if (size.width === 0) return;
    setView(fitViewport(state.width, state.height, size.width, size.height, fit_margin_px));
    fit_pending = false;
  };
  /** Another document: fit it now, or once the canvas has a size. */
  const refit = () => {
    fit_pending = true;
    flush();
    fit();
  };
  const resize = (width: number, height: number) => {
    setCanvasSize({ width, height });
    flush();
    if (fit_pending) fit();
  };

  return { view, setView, canvas_size, resize, fit, refit };
}

export function createCanvasHooks() {
  const [overlays, setOverlays] = createSignal<readonly CanvasOverlay[]>([]);
  const [redraw_token, setRedrawToken] = createSignal(0);
  let world_pointer: WorldPointerHandler | null = null;
  let world_cancel: (() => void) | null = null;

  return {
    overlays,
    setOverlays,
    redraw_token,
    /** T5: call after changing what an overlay draws. */
    redraw: () => setRedrawToken((token) => token + 1),
    /** `onCancel` runs when the pointer is lost mid-drag. */
    setWorldPointer: (
      handler: WorldPointerHandler | null,
      onCancel: (() => void) | null = null,
    ) => {
      world_pointer = handler;
      world_cancel = onCancel;
    },
    /** True when the hook keeps the event from the editor. */
    takePointer: (phase: PointerPhase, input: PointerInput) =>
      world_pointer?.(phase, input) === true,
    cancelPointer: () => world_cancel?.(),
  };
}
