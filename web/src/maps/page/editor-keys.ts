// The builder's keyboard: which key runs which editor command.
import { isMac } from "../../platform";
import type { PieceId } from "../editor/state";
import type { createEditCommands } from "./edit-commands";
import type { createGestureInput } from "./gesture-input";
import {
  cancelGesture,
  closePolygon,
  type Context,
  type Gesture,
  type KeyAction,
  keyPolicy,
  modifiers,
  removeLastVertex,
  type Tool,
} from "./interaction";

const tool_for_action: Partial<Record<KeyAction, Tool>> = {
  tool_select: "select",
  tool_polygon: "polygon",
  tool_rectangle: "rectangle",
  tool_rotate: "rotate",
  tool_access: "access",
};

export interface EditorKeyOptions {
  context: () => Context;
  gesture: () => Gesture;
  applyStep: ReturnType<typeof createGestureInput>["applyStep"];
  commands: ReturnType<typeof createEditCommands>;
  selectTool: (tool: Tool) => void;
  setSelection: (ids: PieceId[]) => void;
}

export function createKeyHandler(options: EditorKeyOptions) {
  const { gesture, applyStep, commands } = options;

  /** Runs a key action; returns false when it does not apply (the key then keeps its meaning). */
  const runAction = (action: KeyAction, save: () => void): boolean => {
    const next_tool = tool_for_action[action];
    if (next_tool !== undefined) options.selectTool(next_tool);
    else if (action === "delete") commands.deleteSelection();
    else if (action === "rotate_cw") commands.rotateSelection(1);
    else if (action === "rotate_ccw") commands.rotateSelection(-1);
    else if (action === "undo") commands.undoEdit();
    else if (action === "redo") commands.redoEdit();
    else if (action === "save") save();
    else return runGestureAction(action);
    return true;
  };

  const runGestureAction = (action: KeyAction): boolean => {
    const g = gesture();
    if (action === "close_polygon") {
      if (g.kind !== "polygon") return false;
      applyStep(closePolygon(options.context(), g));
    } else if (action === "remove_last_vertex") {
      if (g.kind === "polygon" || g.kind === "wall") applyStep(removeLastVertex(g));
      else commands.deleteSelection();
    } else if (action === "cancel") {
      if (g.kind === "idle") options.setSelection([]);
      else applyStep(cancelGesture(g));
    }
    return true;
  };

  return (event: KeyboardEvent, save: () => void) => {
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
}
