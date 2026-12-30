// The deployed Units: Bases in seat colours, names, damage, selection and coherency, and the
// Damage numbers floating over them.
import type { Model, Unit } from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { baseHalfWidth, baseReach } from "./base-shape";
import { deployedUnits } from "./battlefield";
import { type BoardPalette, ownerColours, type SeatColours } from "./board-palette";
import type { BoardScene } from "./board-state";
import { floatRunning, damageMarkOf } from "./damage";
import { basePath, circlePath, label, radiusPx } from "./draw-shapes";
import { glidedPosition, glideRunning } from "./glide";
import { isSpent } from "./highlight";
import type { UnitImages } from "./unit-image-cache";

export const ring_gap_px = 3;
const name_lift_px = 10;
const dash_px = [4, 3];
const burrowed_alpha = 0.4;
/** The outline of an image widens with the Base, between these. */
const outline_px_min = 2.5;
const outline_px_max = 6;
const outline_per_radius = 0.12;
/**
 * A cross Base's arms are too thin to show an image, so it sits in a disc at the hub: half the arm,
 * big enough to recognise while the arm ends still show the true footprint.
 */
const hub_disc_per_half_spine = 0.5;
/** A Damage number starts this far above the Base and name, and climbs as far again. */
const float_lift_px = 26;
const float_rise_px = 18;
const float_font = "bold 18px sans-serif";
const damage_mark_radius_px = 8;

export function drawUnits(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  scene: BoardScene,
  now_ms: number,
  images: UnitImages,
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
    const image = images(unit);
    for (const model of unit.models) {
      drawModel(ctx, camera, palette, scene, unit, model, image, now_ms);
    }
    drawDamageMark(ctx, camera, palette, scene, unit);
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
  image: CanvasImageSource | undefined,
  now_ms: number,
): void {
  const seat = ownerColours(palette, scene.view, unit.owner);
  if (image === undefined) drawPlain(ctx, camera, seat, unit, model);
  else if ("cross" in model.base) {
    drawPlain(ctx, camera, seat, unit, model);
    const radius = radiusPx(camera, model.base.cross.half_spine * hub_disc_per_half_spine);
    drawHubDisc(ctx, camera, seat, unit, model, radius, image);
  } else drawPicture(ctx, camera, seat, unit, model, image);
  drawRings(ctx, camera, palette, scene, unit, model, now_ms);
}

/** A Base with no image: filled and edged in its seat's colours. */
function drawPlain(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  seat: SeatColours,
  unit: Unit,
  model: Model,
): void {
  basePath(ctx, camera, model.position, model.base, model.facing);
  // Placeholder for the burrowed art: faded fill, dashed edge.
  const burrowed = unit.statuses.burrowed;
  const alpha = ctx.globalAlpha;
  if (burrowed) ctx.globalAlpha = alpha * burrowed_alpha;
  ctx.fillStyle = seat.fill;
  ctx.fill();
  ctx.globalAlpha = alpha;
  ctx.strokeStyle = seat.edge;
  ctx.lineWidth = 1.5;
  if (burrowed) ctx.setLineDash(dash_px);
  ctx.stroke();
  ctx.setLineDash([]);
}

/** The image clipped to the Base, inside an outline in the seat's colour. */
function drawPicture(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  seat: SeatColours,
  unit: Unit,
  model: Model,
  image: CanvasImageSource,
): void {
  const burrowed = unit.statuses.burrowed;
  const alpha = ctx.globalAlpha;
  // The square around the whole Base, so every part of a long Base is under the image.
  const reach = radiusPx(camera, baseReach(model.base));
  const at = toScreen(camera, model.position);
  ctx.save();
  basePath(ctx, camera, model.position, model.base, model.facing);
  ctx.clip();
  if (burrowed) ctx.globalAlpha = alpha * burrowed_alpha;
  ctx.drawImage(image, at.x - reach, at.y - reach, 2 * reach, 2 * reach);
  ctx.restore();
  const half_width = radiusPx(camera, baseHalfWidth(model.base));
  const wide = half_width * outline_per_radius;
  const width = Math.min(Math.max(wide, outline_px_min), outline_px_max);
  ctx.strokeStyle = seat.fill;
  ctx.lineWidth = width;
  if (burrowed) ctx.setLineDash(dash_px);
  // Grown inwards: the outer edge stays put, clear of the rings around the Base.
  const inset = (width - outline_px_min) / 2;
  basePath(ctx, camera, model.position, model.base, model.facing, -inset);
  ctx.stroke();
  ctx.setLineDash([]);
  // The width a plain Base leaves, so nothing drawn later inherits the wide outline.
  ctx.lineWidth = 1.5;
}

/** The image in a disc over a Base's centre, inside a thin ring in the seat's colour. */
function drawHubDisc(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  seat: SeatColours,
  unit: Unit,
  model: Model,
  radius: number,
  image: CanvasImageSource,
): void {
  const burrowed = unit.statuses.burrowed;
  const alpha = ctx.globalAlpha;
  const at = toScreen(camera, model.position);
  ctx.save();
  circlePath(ctx, camera, model.position, radius);
  ctx.clip();
  if (burrowed) ctx.globalAlpha = alpha * burrowed_alpha;
  ctx.drawImage(image, at.x - radius, at.y - radius, 2 * radius, 2 * radius);
  ctx.restore();
  ctx.strokeStyle = seat.fill;
  ctx.lineWidth = 1.5;
  if (burrowed) ctx.setLineDash(dash_px);
  circlePath(ctx, camera, model.position, radius);
  ctx.stroke();
  ctx.setLineDash([]);
}

/** Selection, hover, "may act" and out of coherency, each a ring around the Base. */
function drawRings(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  scene: BoardScene,
  unit: Unit,
  model: Model,
  now_ms: number,
): void {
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
    // As heavy as the selection or "may act" ring under it, when there is one.
    ctx.lineWidth = scene.selected === unit.id || scene.able.includes(unit.id) ? 2 : 1.5;
    ctx.setLineDash(dash_px);
    basePath(ctx, camera, model.position, model.base, model.facing, 2 * ring_gap_px);
    ctx.stroke();
    ctx.setLineDash([]);
  }
}

/** The marker a hurt Unit keeps on one Base: "-2" Hit Points lost, or "◇1" Shield left. */
function drawDamageMark(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  scene: BoardScene,
  unit: Unit,
): void {
  const leader = scene.marks.leaders.get(unit.id);
  const mark = damageMarkOf(unit, scene.shield(unit), leader, scene.view.decisions.at(-1));
  const model = mark === null ? undefined : unit.models[mark.model];
  if (mark === null || model === undefined) return;
  const lost = mark.kind === "lost";
  const colour = lost ? palette.bad : palette.access;
  const screen = toScreen(camera, model.position);
  ctx.beginPath();
  ctx.arc(screen.x, screen.y, damage_mark_radius_px, 0, 2 * Math.PI);
  ctx.fillStyle = palette.field;
  ctx.fill();
  const text = lost ? `-${mark.amount}` : `◇${mark.amount}`;
  label(ctx, camera, model.position, text, colour, 0);
}

/** The Damage just dealt, over its Unit. It climbs, unless effects are off or motion reduced. */
export function drawFloats(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  scene: BoardScene,
  now_ms: number,
): void {
  for (const float of scene.marks.floats) {
    if (!floatRunning(float, now_ms)) continue;
    const part = Math.max(now_ms - float.started_ms, 0) / float.duration_ms;
    const rise = scene.glow === "pulse" ? part * float_rise_px : 0;
    const lift = radiusPx(camera, float.reach) + float_lift_px + rise;
    label(ctx, camera, float.at, `-${float.amount}`, palette.bad, lift, float_font);
  }
}
