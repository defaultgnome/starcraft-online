// The deployed Units: Bases in seat colours, names, damage, selection and coherency.
import type { Model, Unit } from "../../gen/engine";
import type { Viewport } from "../../maps/page/viewport";
import { baseReach } from "./base-shape";
import { deployedUnits } from "./battlefield";
import { type BoardPalette, ownerColours } from "./board-palette";
import type { BoardScene } from "./board-state";
import { basePath, label, radiusPx } from "./draw-shapes";
import { glidedPosition, glideRunning } from "./glide";
import { isSpent } from "./highlight";

export const ring_gap_px = 3;
const name_lift_px = 10;
const dash_px = [4, 3];

export function drawUnits(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  scene: BoardScene,
  now_ms: number,
): void {
  const deployed = deployedUnits(scene.view.units);
  // Copies only while a glide moves the Models: a still board draws the view as it is.
  const units = glideRunning(scene.glide, now_ms)
    ? deployed.map((unit) => ({
        ...unit,
        models: unit.models.map((model, index) => ({
          ...model,
          position: glidedPosition(scene.glide, unit.id, index, model.position, now_ms),
        })),
      }))
    : deployed;
  for (const unit of units) {
    ctx.globalAlpha = scene.dragging === unit.id || isSpent(unit, scene.view) ? 0.5 : 1;
    for (const model of unit.models) drawModel(ctx, camera, palette, scene, unit, model, now_ms);
    ctx.globalAlpha = 1;
  }
  // After every Base, so no neighbour covers a name.
  for (const unit of units) {
    const first = unit.models[0];
    if (first === undefined) continue;
    const lift = radiusPx(camera, baseReach(first.base)) + name_lift_px;
    label(ctx, camera, first.position, scene.name(unit), palette.text, lift);
  }
}

function drawModel(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  scene: BoardScene,
  unit: Unit,
  model: Model,
  now_ms: number,
): void {
  const seat = ownerColours(palette, scene.view, unit.owner);
  basePath(ctx, camera, model.position, model.base, model.facing);
  // Placeholder for the burrowed art: faded fill, dashed edge.
  const burrowed = unit.statuses.burrowed;
  const alpha = ctx.globalAlpha;
  if (burrowed) ctx.globalAlpha = alpha * 0.4;
  ctx.fillStyle = seat.fill;
  ctx.fill();
  ctx.globalAlpha = alpha;
  ctx.strokeStyle = seat.edge;
  ctx.lineWidth = 1.5;
  if (burrowed) ctx.setLineDash(dash_px);
  ctx.stroke();
  ctx.setLineDash([]);
  if (scene.selected === unit.id) {
    ctx.strokeStyle = palette.selection;
    ctx.lineWidth = 2;
    basePath(ctx, camera, model.position, model.base, model.facing, ring_gap_px);
    ctx.stroke();
  }
  if (scene.hovered === unit.id && scene.selected !== unit.id) {
    ctx.strokeStyle = palette.text;
    ctx.lineWidth = 1.5;
    basePath(ctx, camera, model.position, model.base, model.facing, ring_gap_px);
    ctx.stroke();
  }
  if (scene.able.includes(unit.id) && scene.selected !== unit.id) {
    // A soft pulse; still when effects are off or motion is reduced.
    const beat = scene.glow === "pulse" ? 0.5 + 0.5 * Math.sin(now_ms / 350) : 1;
    const was = ctx.globalAlpha;
    ctx.globalAlpha = was * (0.35 + 0.65 * beat);
    ctx.strokeStyle = palette.ok;
    ctx.lineWidth = 2;
    basePath(ctx, camera, model.position, model.base, model.facing, ring_gap_px + 1);
    ctx.stroke();
    ctx.globalAlpha = was;
  }
  if (unit.in_coherency === false) {
    ctx.strokeStyle = palette.bad;
    ctx.setLineDash(dash_px);
    basePath(ctx, camera, model.position, model.base, model.facing, 2 * ring_gap_px);
    ctx.stroke();
    ctx.setLineDash([]);
  }
  if (model.damage > 0) {
    label(ctx, camera, model.position, `${model.damage}`, palette.selection, 0);
  }
}
