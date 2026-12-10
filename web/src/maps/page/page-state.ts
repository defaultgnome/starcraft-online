// The map builder page's editing state: history, selection, tool, view, the pointer and key
// handlers that feed the gesture reducer, and the rules engine with its load check of the map.
// File access lives in file-state.ts.
import { createMemo, createSignal, flush } from "solid-js";
import type { Answer } from "../../engine/answer";
import type { Engine } from "../../engine/engine";
import { loadEngine } from "../../engine/load";
import type { WasmResult } from "../../gen/engine";
import {
  canRedo,
  canUndo,
  commit,
  type History,
  redo,
  startHistory,
  undo,
} from "../editor/history";
import { type OpResult, deletePieces, removeAccessPoint, rotatePieces } from "../editor/ops";
import {
  emptyState,
  type EditorState,
  type PieceId,
  type PieceProps,
  piece_props_default,
} from "../editor/state";
import { validateState } from "../editor/validate";
import { battlefieldFrom } from "../preview/model";
import { isMac } from "../../platform";
import { toast } from "../../ui/toast";
import type { CanvasOverlay, Scene } from "./draw";
import {
  type AccessRef,
  keyPolicy,
  modifiers,
  cancelGesture,
  closePolygon,
  type Context,
  type Gesture,
  type KeyAction,
  type PointerInput,
  pointerDown,
  pointerMove,
  pointerUp,
  previewResult,
  pruneAccessSelection,
  pruneSelection,
  removeLastVertex,
  type Step,
  type Tool,
} from "./interaction";
import { fitViewport, pan, type Viewport } from "./viewport";

export type PointerPhase = "down" | "move" | "up";

/** T5 hook: sees every canvas pointer event first; return true to keep it from the editor. */
export type WorldPointerHandler = (phase: PointerPhase, input: PointerInput) => boolean;

const grid_default = 50;
const load_failure = "Can't load the rules engine.";
const fit_margin_px = 24;
const tool_for_action: Partial<Record<KeyAction, Tool>> = {
  tool_select: "select",
  tool_polygon: "polygon",
  tool_rectangle: "rectangle",
  tool_rotate: "rotate",
  tool_access: "access",
};

export type EditorPage = ReturnType<typeof createEditorPage>;

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function createEditorPage() {
  const [edits, setEdits] = createSignal<History>(startHistory(emptyState("Untitled", 5400, 3600)));
  const [selection, setSelection] = createSignal<PieceId[]>([]);
  const [tool, setTool] = createSignal<Tool>("select");
  const [grid, setGrid] = createSignal(grid_default);
  const [props, setProps] = createSignal<PieceProps>(piece_props_default);
  const [gesture, setGesture] = createSignal<Gesture>({ kind: "idle" });
  const [access_selected, setAccessSelected] = createSignal<AccessRef | null>(null);
  const [view, setView] = createSignal<Viewport>({ scale: 0.1, offset_x: 0, offset_y: 0 });
  const [canvas_size, setCanvasSize] = createSignal({ width: 0, height: 0 });
  const [overlays, setOverlays] = createSignal<readonly CanvasOverlay[]>([]);
  const [redraw_token, setRedrawToken] = createSignal(0);
  let world_pointer: WorldPointerHandler | null = null;
  let world_cancel: (() => void) | null = null;
  let fit_pending = true;
  const [engine, setEngine] = createSignal<Engine | null>(null);
  const [engine_error, setEngineError] = createSignal<string | null>(null);

  const loadRules = () => {
    setEngineError(null);
    loadEngine().then(setEngine, (error: unknown) => {
      setEngineError(error instanceof Error ? error.message : load_failure);
    });
  };
  loadRules();

  const present = () => edits().present;
  // One conversion per committed state: a viewpoint drag does not re-serialise the map.
  const battlefield = createMemo(() => battlefieldFrom(present()));
  const check = createMemo(() => ask(engine(), (e) => e.checkBattlefield(battlefield())));
  // Until the engine answers, only the editor's own check runs.
  const problems = createMemo(() => {
    const answer = check();
    return validateState(present(), answer.kind === "ok" ? answer.value.problems : []);
  });
  const context = (): Context => ({
    state: present(),
    // A stale id would trip the reducer's piece lookups, so only live ids go in.
    selection: pruneSelection(present(), selection()),
    access_selected: pruneAccessSelection(present(), access_selected()),
    tool: tool(),
    grid: grid(),
    props: props(),
    units_per_px: 1 / view().scale,
  });
  const scene = createMemo((): Scene => {
    const result = previewResult(context(), gesture());
    return {
      state: result?.ok ? result.state : present(),
      selection: pruneSelection(present(), selection()),
      access_selected: pruneAccessSelection(present(), access_selected()),
      gesture: gesture(),
      problems: problems(),
      grid: grid(),
      refused: result !== null && !result.ok,
    };
  });

  const fitView = () => {
    const size = canvas_size();
    const state = present();
    if (size.width === 0) return;
    setView(fitViewport(state.width, state.height, size.width, size.height, fit_margin_px));
    fit_pending = false;
  };

  /** Replaces the document (open, new): history restarts and the view refits. */
  const load = (state: EditorState) => {
    setEdits(startHistory(state));
    setSelection([]);
    setAccessSelected(null);
    setGesture({ kind: "idle" });
    fit_pending = true;
    flush();
    fitView();
  };

  const resize = (width: number, height: number) => {
    setCanvasSize({ width, height });
    flush();
    if (fit_pending) fitView();
  };

  const applyStep = (step: Step) => {
    setGesture(step.gesture);
    if (step.commit !== undefined)
      setEdits((history) => commit(history, step.commit as EditorState));
    if (step.selection !== undefined) {
      setSelection(step.selection);
      setAccessSelected(null);
    }
    if (step.access_selected !== undefined) setAccessSelected(step.access_selected);
    if (step.refused !== undefined) toast(step.refused, "error");
    if (step.pan !== undefined) setView((v) => pan(v, step.pan?.dx ?? 0, step.pan?.dy ?? 0));
    flush();
  };

  const pointer = (phase: PointerPhase, input: PointerInput) => {
    if (world_pointer?.(phase, input) === true) return;
    const ctx = context();
    const g = gesture();
    if (phase === "down") applyStep(pointerDown(ctx, g, input));
    else if (phase === "move") applyStep(pointerMove(ctx, g, input));
    else applyStep(pointerUp(ctx, g, input));
  };

  /** Commits an editor operation; a refusal is toasted and nothing changes. */
  const applyOp = (result: OpResult, select?: boolean) => {
    if (!result.ok) {
      toast(result.reason, "error");
      return false;
    }
    setEdits((history) => commit(history, result.state));
    if (select === true) setSelection(result.ids);
    flush();
    return true;
  };

  const deleteSelection = () => {
    const picked = access_selected();
    if (picked !== null) {
      setAccessSelected(null);
      // The pick may be stale (the panel removed it or its piece): then Delete does nothing.
      const access = pruneAccessSelection(present(), picked);
      if (access !== null) applyOp(removeAccessPoint(present(), access.id, access.index));
      return;
    }
    const ids = selection();
    if (ids.length === 0) return;
    if (applyOp(deletePieces(present(), ids))) setSelection([]);
  };
  const rotateSelection = (quarters: number) => {
    applyOp(rotatePieces(present(), selection(), { quarters }, grid()));
  };
  /** Undo or redo. The new present is computed here: a signal read still shows the old one. */
  const travel = (step: (history: History) => History) => {
    const next = step(edits());
    setEdits(next);
    setSelection((ids) => pruneSelection(next.present, ids));
    setAccessSelected(null);
    setGesture({ kind: "idle" });
    flush();
  };
  const undoEdit = () => travel(undo);
  const redoEdit = () => travel(redo);
  /** The pointer was lost mid-drag (cancel, capture taken away): drop the drag, keep a polygon. */
  const abortDrag = () => {
    world_cancel?.();
    const g = gesture();
    if (g.kind !== "idle" && g.kind !== "polygon") applyStep(cancelGesture(g));
  };
  const selectTool = (next: Tool) => {
    setTool(next);
    setAccessSelected(null);
    setGesture({ kind: "idle" });
    flush();
  };

  /** Runs a key action; returns false when it does not apply (the key then keeps its meaning). */
  const runAction = (action: KeyAction, save: () => void): boolean => {
    const next_tool = tool_for_action[action];
    if (next_tool !== undefined) selectTool(next_tool);
    else if (action === "delete") deleteSelection();
    else if (action === "rotate_cw") rotateSelection(1);
    else if (action === "rotate_ccw") rotateSelection(-1);
    else if (action === "undo") undoEdit();
    else if (action === "redo") redoEdit();
    else if (action === "save") save();
    else return runGestureAction(action);
    return true;
  };

  const runGestureAction = (action: KeyAction): boolean => {
    const g = gesture();
    if (action === "close_polygon") {
      if (g.kind !== "polygon") return false;
      applyStep(closePolygon(context(), g));
    } else if (action === "remove_last_vertex") {
      if (g.kind === "polygon") applyStep(removeLastVertex(g));
      else deleteSelection();
    } else if (action === "cancel") {
      if (g.kind === "idle") setSelection([]);
      else applyStep(cancelGesture(g));
    }
    return true;
  };

  const onKey = (event: KeyboardEvent, save: () => void) => {
    const target = event.target instanceof HTMLElement ? event.target : null;
    const action = keyPolicy({
      key: event.key,
      ...modifiers(event, isMac),
      shift: event.shiftKey,
      alt: event.altKey,
      repeat: event.repeat,
      in_input:
        target !== null &&
        (target.isContentEditable || ["INPUT", "TEXTAREA", "SELECT"].includes(target.tagName)),
      on_board: target === null || target === document.body || target.tagName === "CANVAS",
      dialog_open: document.querySelector("dialog[open]") !== null,
    });
    if (action === null) return;
    if (runAction(action, save)) event.preventDefault();
  };

  return {
    engine,
    engine_error,
    retry: loadRules,
    battlefield,
    /** The engine's load check of the map. */
    check,
    edits,
    present,
    selection,
    setSelection,
    tool,
    selectTool,
    grid,
    setGrid,
    props,
    setProps,
    gesture,
    view,
    setView,
    canvas_size,
    resize,
    scene,
    problems,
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
    pointer,
    abortDrag,
    closeOutline: () => applyStep(closePolygon(context(), gesture())),
    applyOp,
    deleteSelection,
    rotateSelection,
    undoEdit,
    redoEdit,
    can_undo: () => canUndo(edits()),
    can_redo: () => canRedo(edits()),
    fit: fitView,
    load,
    onKey,
  };
}

export const waiting: Answer<never> = { kind: "waiting" };

/** Runs one engine call; a refusal or a trap becomes a message. */
export function ask<T>(engine: Engine | null, call: (engine: Engine) => WasmResult<T>): Answer<T> {
  if (engine === null) return waiting;
  try {
    const result = call(engine);
    if ("failure" in result) return { kind: "failed", message: result.failure };
    return { kind: "ok", value: result.ok };
  } catch (error) {
    return { kind: "failed", message: error instanceof Error ? error.message : load_failure };
  }
}
