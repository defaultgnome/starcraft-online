// What the preview draws on the canvas: the gap clearance layer and the line of sight.
import type { Answer } from "../../engine/answer";
import type { ClearanceObstacles, LineOfSight } from "../../gen/engine";
import { drawZones } from "../../game/board/draw-zones";
import type { ZonesDrawn } from "../../game/board/zones";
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
  deployment: ZonesDrawn | null;
}

/** Drawn dashed, as the game draws a Deployment Card being drafted. */
function deploymentOverlay(drawn: ZonesDrawn): CanvasOverlay {
  return {
    id: "preview-deployment",
    draw: (ctx, view, palette) => drawZones(ctx, view, palette, drawn, "preview"),
  };
}

/** Card, then clearance, so the sight line draws over both. A layer with no answer is left out. */
export function previewOverlays(state: EditorState, answers: PreviewAnswers): CanvasOverlay[] {
  const { clearance, mode, sight, line_of_sight, deployment } = answers;
  const overlays: CanvasOverlay[] = [];
  if (deployment !== null) overlays.push(deploymentOverlay(deployment));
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
