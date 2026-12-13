// Feeds canvas pointer events to the gesture reducer and applies the steps it returns.
import { flush, type Setter } from "solid-js";
import { toast } from "../../ui/toast";
import { commit, type History } from "../editor/history";
import type { EditorState, PieceId } from "../editor/state";
import type { createCanvasHooks } from "./canvas-state";
import {
  type AccessRef,
  cancelGesture,
  closePolygon,
  type Context,
  type Gesture,
  type PointerInput,
  pointerDown,
  pointerMove,
  pointerUp,
  type Step,
} from "./interaction";
import type { PointerPhase } from "./page-state";
import { pan, type Viewport } from "./viewport";

export interface GestureInputOptions {
  context: () => Context;
  gesture: () => Gesture;
  setGesture: Setter<Gesture>;
  setEdits: Setter<History>;
  setSelection: Setter<PieceId[]>;
  setAccessSelected: Setter<AccessRef | null>;
  setView: Setter<Viewport>;
  hooks: Pick<ReturnType<typeof createCanvasHooks>, "takePointer" | "cancelPointer">;
}

export function createGestureInput(options: GestureInputOptions) {
  const { context, gesture, setSelection, setAccessSelected, hooks } = options;

  const applyStep = (step: Step) => {
    options.setGesture(step.gesture);
    if (step.commit !== undefined)
      options.setEdits((history) => commit(history, step.commit as EditorState));
    if (step.selection !== undefined) {
      setSelection(step.selection);
      setAccessSelected(null);
    }
    if (step.access_selected !== undefined) setAccessSelected(step.access_selected);
    if (step.refused !== undefined) toast(step.refused, "error");
    if (step.pan !== undefined)
      options.setView((v) => pan(v, step.pan?.dx ?? 0, step.pan?.dy ?? 0));
    flush();
  };

  const pointer = (phase: PointerPhase, input: PointerInput) => {
    if (hooks.takePointer(phase, input)) return;
    const ctx = context();
    const g = gesture();
    if (phase === "down") applyStep(pointerDown(ctx, g, input));
    else if (phase === "move") applyStep(pointerMove(ctx, g, input));
    else applyStep(pointerUp(ctx, g, input));
  };

  /** The pointer was lost mid-drag (cancel, capture taken away): drop the drag, keep an outline. */
  const abortDrag = () => {
    hooks.cancelPointer();
    const g = gesture();
    const outline = g.kind === "polygon" || g.kind === "wall";
    if (g.kind !== "idle" && !outline) applyStep(cancelGesture(g));
  };

  return {
    applyStep,
    pointer,
    abortDrag,
    closeOutline: () => applyStep(closePolygon(context(), gesture())),
  };
}
