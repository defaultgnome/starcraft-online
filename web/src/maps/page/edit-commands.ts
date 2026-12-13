// The editor's commands on the committed document: operations on the selection, undo and redo.
import { flush, type Setter } from "solid-js";
import { toast } from "../../ui/toast";
import { canRedo, canUndo, commit, type History, redo, undo } from "../editor/history";
import { deletePieces, type OpResult, removeAccessPoint, rotatePieces } from "../editor/ops";
import type { PieceId } from "../editor/state";
import { type AccessRef, type Gesture, pruneAccessSelection, pruneSelection } from "./interaction";

export interface EditCommandOptions {
  edits: () => History;
  setEdits: Setter<History>;
  selection: () => PieceId[];
  setSelection: Setter<PieceId[]>;
  access_selected: () => AccessRef | null;
  setAccessSelected: Setter<AccessRef | null>;
  setGesture: Setter<Gesture>;
  grid: () => number;
}

export function createEditCommands(options: EditCommandOptions) {
  const { edits, setEdits, selection, setSelection, setAccessSelected } = options;
  const present = () => edits().present;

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
    const picked = options.access_selected();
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
    applyOp(rotatePieces(present(), selection(), { quarters }, options.grid()));
  };
  /** Undo or redo. The new present is computed here: a signal read still shows the old one. */
  const travel = (step: (history: History) => History) => {
    const next = step(edits());
    setEdits(next);
    setSelection((ids) => pruneSelection(next.present, ids));
    setAccessSelected(null);
    options.setGesture({ kind: "idle" });
    flush();
  };

  return {
    applyOp,
    deleteSelection,
    rotateSelection,
    undoEdit: () => travel(undo),
    redoEdit: () => travel(redo),
    can_undo: () => canUndo(edits()),
    can_redo: () => canRedo(edits()),
  };
}
