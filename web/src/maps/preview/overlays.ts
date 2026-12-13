// What the preview draws on the canvas: the gap clearance layer and the line of sight.
import type { Answer } from "../../engine/answer";
import type { ClearanceObstacles, LineOfSight } from "../../gen/engine";
import type { EditorState } from "../editor/state";
import type { CanvasOverlay } from "../page/draw";
import { shapesOverlay } from "./draw-shapes";
import type { Sight } from "./model";
import { type ClearanceSize, clearanceShapes, sightShapes } from "./shapes";

export type ClearanceMode = "off" | ClearanceSize;

export interface PreviewAnswers {
  clearance: Answer<ClearanceObstacles>;
  mode: ClearanceMode;
  sight: Sight;
  line_of_sight: Answer<LineOfSight>;
}

/** Clearance first, so the sight line draws over it. A layer with no answer is left out. */
export function previewOverlays(state: EditorState, answers: PreviewAnswers): CanvasOverlay[] {
  const { clearance, mode, sight, line_of_sight } = answers;
  const overlays: CanvasOverlay[] = [];
  if (mode !== "off" && clearance.kind === "ok") {
    const shapes = clearanceShapes(state, clearance.value, mode);
    overlays.push(shapesOverlay("preview-clearance", shapes));
  }
  if (line_of_sight.kind === "ok") {
    const shapes = sightShapes(state, sight, line_of_sight.value);
    overlays.push(shapesOverlay("preview-sight", shapes));
  }
  return overlays;
}
