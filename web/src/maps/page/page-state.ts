// The map builder page's editing state: history, selection, tool, view and the drawn scene.
// Commands, pointer gestures, keys and the rules engine each have their own file; file access
// lives in file-state.ts.
import { createMemo, createSignal, flush } from "solid-js";
import { type History, startHistory } from "../editor/history";
import {
  emptyState,
  type EditorState,
  type PieceId,
  type PieceProps,
  piece_props_default,
} from "../editor/state";
import { validateState } from "../editor/validate";
import { createCanvasHooks, createCanvasView } from "./canvas-state";
import type { Scene } from "./draw";
import { createEditCommands } from "./edit-commands";
import { createKeyHandler } from "./editor-keys";
import { createGestureInput } from "./gesture-input";
import {
  type AccessRef,
  type Context,
  type Gesture,
  previewResult,
  pruneAccessSelection,
  pruneSelection,
  type Tool,
} from "./interaction";
import { createRules } from "./rules";
import type { Viewport } from "./viewport";

export type PointerPhase = "down" | "move" | "up";

const grid_default = 50;

export type EditorPage = ReturnType<typeof createEditorPage>;

export function createEditorPage() {
  const [edits, setEdits] = createSignal<History>(startHistory(emptyState("Untitled", 5400, 3600)));
  const [selection, setSelection] = createSignal<PieceId[]>([]);
  const [tool, setTool] = createSignal<Tool>("select");
  const [grid, setGrid] = createSignal(grid_default);
  const [props, setProps] = createSignal<PieceProps>(piece_props_default);
  const [gesture, setGesture] = createSignal<Gesture>({ kind: "idle" });
  const [access_selected, setAccessSelected] = createSignal<AccessRef | null>(null);
  const present = () => edits().present;
  const rules = createRules(present);
  const { refit, ...canvas_view } = createCanvasView(present);
  const { takePointer, cancelPointer, ...hooks } = createCanvasHooks();

  const { context, problems, scene } = createScene({
    present,
    check: rules.check,
    selection,
    access_selected,
    gesture,
    tool,
    grid,
    props,
    view: canvas_view.view,
  });

  const setters = { setEdits, setSelection, setAccessSelected, setGesture };
  const commands = createEditCommands({ ...setters, edits, selection, access_selected, grid });
  const { applyStep, ...input } = createGestureInput({
    ...setters,
    context,
    gesture,
    setView: canvas_view.setView,
    hooks: { takePointer, cancelPointer },
  });
  const selectTool = (next: Tool) => {
    setTool(next);
    setAccessSelected(null);
    setGesture({ kind: "idle" });
    flush();
  };
  const keys = { context, gesture, applyStep, commands, selectTool, setSelection };
  const onKey = createKeyHandler(keys);

  /** Replaces the document (open, new): history restarts and the view refits. */
  const load = (state: EditorState) => {
    setEdits(startHistory(state));
    setSelection([]);
    setAccessSelected(null);
    setGesture({ kind: "idle" });
    refit();
  };

  const document_state = {
    edits,
    present,
    selection,
    setSelection,
    gesture,
    scene,
    problems,
    load,
  };
  const tools = { tool, selectTool, grid, setGrid, props, setProps, onKey };
  return { ...rules, ...canvas_view, ...hooks, ...commands, ...input, ...document_state, ...tools };
}

interface SceneOptions {
  present: () => EditorState;
  check: ReturnType<typeof createRules>["check"];
  selection: () => PieceId[];
  access_selected: () => AccessRef | null;
  gesture: () => Gesture;
  tool: () => Tool;
  grid: () => number;
  props: () => PieceProps;
  view: () => Viewport;
}

/** The reducer's context, the map's problems, and what the canvas draws. */
function createScene(options: SceneOptions) {
  const { present, gesture } = options;
  // Until the engine answers, only the editor's own check runs.
  const problems = createMemo(() => {
    const answer = options.check();
    return validateState(present(), answer.kind === "ok" ? answer.value.problems : []);
  });
  const context = (): Context => ({
    state: present(),
    // A stale id would trip the reducer's piece lookups, so only live ids go in.
    selection: pruneSelection(present(), options.selection()),
    access_selected: pruneAccessSelection(present(), options.access_selected()),
    tool: options.tool(),
    grid: options.grid(),
    props: options.props(),
    units_per_px: 1 / options.view().scale,
  });
  const scene = createMemo(() => sceneOf(context(), gesture(), problems()));
  return { context, problems, scene };
}

function sceneOf(context: Context, gesture: Gesture, problems: Scene["problems"]): Scene {
  const result = previewResult(context, gesture);
  const { state, selection, access_selected, grid } = context;
  return {
    state: result?.ok ? result.state : state,
    selection,
    access_selected,
    gesture,
    problems,
    grid,
    refused: result !== null && !result.ok,
  };
}
