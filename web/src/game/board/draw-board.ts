// The board's draw order, bottom layer first.
import { byId } from "../../data/ids";
import type { Viewport } from "../../maps/page/viewport";
import { baseReach } from "./base-shape";
import type { BoardPalette } from "./board-palette";
import type { BoardScene } from "./board-state";
import {
  drawCasualties,
  drawDeployPick,
  drawLeaderRing,
  drawMarked,
  drawTemplate,
  drawPreview,
  drawSpot,
  drawReadout,
  drawRuler,
  drawShading,
  drawSight,
} from "./draw-overlays";
import {
  drawControlAreas,
  drawField,
  drawGridScale,
  drawMarkers,
  drawTerrain,
} from "./draw-terrain";
import { drawFloats, drawUnits } from "./draw-units";
import { drawZones } from "./draw-zones";

export function drawBoard(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  scene: BoardScene,
  size: { width: number; height: number },
  now_ms: number,
): void {
  // Transparent around the field: the slot's pattern and corner brackets show through.
  ctx.clearRect(0, 0, size.width, size.height);
  drawField(ctx, camera, palette, scene.view, scene.tools.grid);
  drawTerrain(ctx, camera, palette, scene.view);
  drawMarkers(ctx, camera, palette, scene.view);
  if (scene.tools.zones) {
    const drafted = scene.zones_preview?.markers ?? [];
    drawControlAreas(ctx, camera, palette, scene.view, drafted);
  }
  if (scene.zones !== null) drawZones(ctx, camera, palette, scene.zones, "placed");
  if (scene.zones_preview !== null) {
    drawZones(ctx, camera, palette, scene.zones_preview, "drafted");
  }
  if (scene.shading.kind === "ok") drawShading(ctx, camera, palette, scene.shading.value);
  drawUnits(ctx, camera, palette, scene, now_ms);
  drawMarked(ctx, camera, palette, scene.view.units, scene.marked);
  drawLeaderRing(ctx, camera, palette, scene.view.units, scene.leaderRing);
  if (scene.casualties !== null) {
    drawCasualties(ctx, camera, palette, scene.view.units, scene.casualties);
  }
  if (scene.blast !== null) drawTemplate(ctx, camera, palette, scene.view.units, scene.blast);
  if (scene.spot !== null) drawSpot(ctx, camera, palette, scene.spot);
  for (const token of scene.ghosts) drawSpot(ctx, camera, palette, token);
  if (scene.deployPick !== null) drawDeployPick(ctx, camera, palette, scene.deployPick);
  if (scene.preview.kind === "ok") {
    const preview = scene.preview.value;
    const unit =
      scene.arriving?.id === preview.move.unit
        ? scene.arriving
        : byId(scene.view.units, preview.move.unit);
    if (unit !== undefined) drawPreview(ctx, camera, palette, unit, preview);
    const leader = unit?.models[preview.move.leader];
    const radius = leader === undefined ? undefined : baseReach(leader.base);
    if (scene.readout !== null && radius !== undefined) {
      drawReadout(ctx, camera, palette, preview.move.to, radius, scene.readout);
    }
  }
  if (scene.sight.kind === "ok") {
    const { units } = scene.view;
    drawSight(ctx, camera, palette, units, scene.sight.value, scene.sight_target);
  }
  // Last, so nothing covers the numbers.
  drawFloats(ctx, camera, palette, scene, now_ms);
  if (scene.tools.grid) drawGridScale(ctx, camera, palette, scene.view.map);
  if (scene.ruler !== null) drawRuler(ctx, camera, palette, scene.ruler);
}
