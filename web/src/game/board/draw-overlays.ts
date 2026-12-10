// What the engine answered, drawn over the board: shading, move preview, sight and ruler.
import type { Base, BlastCover, Model, Point, Shading, Unit } from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { baseReach } from "./base-shape";
import type { BoardPalette } from "./board-palette";
import type { DeployPick, MovePreview, RulerReading, Sight, Spot } from "./board-state";
import { basePath, circlePath, label, linePath, radiusPx } from "./draw-shapes";
import { inchLabel } from "./ruler";
import { shadingCanvas } from "./shading-mask";

const shading_alpha = 0.35;
const dash_px = [6, 4];
const tick_px = 5;
const edge_px = 6;

export function drawShading(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  shading: Shading,
): void {
  const { first, step, columns, rows } = shading;
  // Each sample is the middle of its cell.
  const corner = toScreen(camera, { x: first.x - step / 2, y: first.y - step / 2 });
  const cell_px = step * camera.scale;
  ctx.imageSmoothingEnabled = false;
  ctx.globalAlpha = shading_alpha;
  const image = shadingCanvas(shading, palette.reach);
  ctx.drawImage(image, corner.x, corner.y, columns * cell_px, rows * cell_px);
  ctx.globalAlpha = 1;
}

export function drawPreview(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  unit: Unit,
  preview: MovePreview,
): void {
  const { move, check, followers, lost } = preview;
  // Only the use can judge it (MORPH): nothing to draw.
  if (check.problem === "not_previewed") return;
  const colour = check.problem === null ? palette.ok : palette.bad;
  ctx.strokeStyle = colour;
  ctx.lineWidth = 2;
  ctx.setLineDash(dash_px);
  linePath(ctx, camera, check.path);
  ctx.stroke();
  ctx.setLineDash([]);
  const leader = unit.models[move.leader];
  if (leader !== undefined) {
    ghost(ctx, camera, move.to, leader.base, move.facing ?? leader.facing, colour);
  }
  for (const spot of followers) {
    const model = unit.models[spot.model];
    if (spot.at === null || model === undefined) continue;
    ghost(ctx, camera, spot.at, model.base, spot.facing, colour);
  }
  // Hand-placed Models the engine has not taken yet: all of them or none are drawn above.
  const unaccepted = preview.manual.length === 0 ? preview.placed : [];
  for (const { model, at, facing } of unaccepted) {
    const placed = unit.models[model];
    if (placed === undefined) continue;
    const turned = facing ?? move.facing ?? placed.facing;
    ghost(ctx, camera, at, placed.base, turned, palette.bad);
  }
  for (const index of lost) {
    const model = unit.models[index];
    if (model !== undefined) cross(ctx, camera, model, palette.bad);
  }
}

/** The Base of what is pushed aside, where the player would set it. */
export function drawSpot(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  spot: Spot,
): void {
  ghost(ctx, camera, spot.at, spot.base, spot.facing, palette.ok);
}

export function drawDeployPick(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  { edges, reach, ghost: spot }: DeployPick,
): void {
  ctx.strokeStyle = palette.ok;
  ctx.lineWidth = edge_px;
  for (const { a, b } of edges) {
    linePath(ctx, camera, [a, b]);
    ctx.stroke();
  }
  if (reach !== null) {
    // The same Speed from anywhere along each line the Leading Model starts on.
    ctx.lineWidth = 2;
    ctx.setLineDash(dash_px);
    for (const { a, b } of reach.lines) {
      capsulePath(ctx, camera, a, b, reach.distance);
      ctx.stroke();
    }
    ctx.setLineDash([]);
  }
  if (spot === null) return;
  const colour = spot.ok ? palette.ok : palette.bad;
  ctx.strokeStyle = colour;
  ctx.lineWidth = 2;
  ctx.setLineDash(dash_px);
  linePath(ctx, camera, [spot.from, spot.at]);
  ctx.stroke();
  ctx.setLineDash([]);
  ghost(ctx, camera, spot.at, spot.base, spot.facing, colour);
}

/** The outline of the points within `radius` of the segment a-b, as a closed polygon. */
function capsulePath(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  a: Point,
  b: Point,
  radius: number,
): void {
  const steps = 12;
  const heading = Math.atan2(b.y - a.y, b.x - a.x);
  const ring: Point[] = [];
  // Half a turn round each end, the first from one side of the segment to the other.
  for (const [end, start] of [
    [b, heading - Math.PI / 2],
    [a, heading + Math.PI / 2],
  ] as const) {
    for (let step = 0; step <= steps; step += 1) {
      const angle = start + (Math.PI * step) / steps;
      ring.push({ x: end.x + radius * Math.cos(angle), y: end.y + radius * Math.sin(angle) });
    }
  }
  const first = ring[0];
  if (first !== undefined) ring.push(first);
  linePath(ctx, camera, ring);
}

/** Rings every Model of the Units an Action may name. */
export function drawMarked(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  units: readonly Unit[],
  marked: readonly number[],
): void {
  ctx.strokeStyle = palette.selection;
  ctx.lineWidth = 2;
  ctx.setLineDash([4, 3]);
  for (const unit of units.filter((other) => marked.includes(other.id) && other.deployed)) {
    for (const model of unit.models) {
      basePath(ctx, camera, model.position, model.base, model.facing, 4);
      ctx.stroke();
    }
  }
  ctx.setLineDash([]);
}

export function drawSight(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  units: readonly Unit[],
  sight: Sight,
  sight_target: number | null,
): void {
  const observer = units.find((unit) => unit.id === sight.observer);
  if (observer === undefined) return;
  for (const { unit: id, seen } of sight.targets) {
    const target = units.find((unit) => unit.id === id);
    if (target === undefined) continue;
    const visible = new Set(seen.flat());
    target.models.forEach((model, index) => {
      basePath(ctx, camera, model.position, model.base, model.facing);
      if (visible.has(index)) {
        ctx.strokeStyle = palette.ok;
        ctx.lineWidth = 3;
        ctx.stroke();
      } else {
        ctx.globalAlpha = 0.6;
        ctx.fillStyle = palette.field;
        ctx.fill();
        ctx.globalAlpha = 1;
      }
    });
    if (id === sight_target) sightLines(ctx, camera, palette, observer, target, seen);
  }
}

/** A Blast Template: its circle, and a ring on each Model it covers (Spillover apart). */
export function drawTemplate(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  units: readonly Unit[],
  blast: BlastCover,
): void {
  ctx.strokeStyle = palette.selection;
  ctx.lineWidth = 2;
  ctx.setLineDash(dash_px);
  circlePath(ctx, camera, blast.centre, radiusPx(camera, blast.radius));
  ctx.stroke();
  ctx.setLineDash([]);
  ctx.lineWidth = 3;
  for (const covered of blast.units) {
    ctx.strokeStyle = covered.spillover ? palette.hint : palette.bad;
    const unit = units.find((other) => other.id === covered.unit);
    for (const index of covered.models) {
      const model = unit?.models[index];
      if (model === undefined) continue;
      basePath(ctx, camera, model.position, model.base, model.facing, 3);
      ctx.stroke();
    }
  }
}

export function drawRuler(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  ruler: RulerReading,
): void {
  const a = toScreen(camera, ruler.a);
  const b = toScreen(camera, ruler.b);
  const angle = Math.atan2(b.y - a.y, b.x - a.x);
  const across = { x: -Math.sin(angle) * tick_px, y: Math.cos(angle) * tick_px };
  ctx.strokeStyle = palette.selection;
  ctx.lineWidth = 2;
  linePath(ctx, camera, [ruler.a, ruler.b]);
  for (const end of [a, b]) {
    ctx.moveTo(end.x - across.x, end.y - across.y);
    ctx.lineTo(end.x + across.x, end.y + across.y);
  }
  ctx.stroke();
  const middle = { x: (ruler.a.x + ruler.b.x) / 2, y: (ruler.a.y + ruler.b.y) / 2 };
  const reading = inchLabel(ruler.measure?.distance ?? ruler.length);
  const text = ruler.measure?.engaged ? `${reading} engaged` : reading;
  label(ctx, camera, middle, text, palette.selection, 12);
}

function sightLines(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  observer: Unit,
  target: Unit,
  seen: number[][],
): void {
  ctx.strokeStyle = palette.ok;
  ctx.lineWidth = 1;
  seen.forEach((models, from) => {
    const start = observer.models[from];
    if (start === undefined) return;
    for (const to of models) {
      const end = target.models[to];
      if (end === undefined) continue;
      linePath(ctx, camera, [start.position, end.position]);
      ctx.stroke();
    }
  });
}

function ghost(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  at: Point,
  base: Base,
  facing: number,
  colour: string,
): void {
  basePath(ctx, camera, at, base, facing);
  ctx.globalAlpha = 0.35;
  ctx.fillStyle = colour;
  ctx.fill();
  ctx.globalAlpha = 1;
  ctx.strokeStyle = colour;
  ctx.lineWidth = 2;
  ctx.stroke();
}

function cross(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  model: Model,
  colour: string,
): void {
  const at = toScreen(camera, model.position);
  const arm = radiusPx(camera, baseReach(model.base));
  // ponytail: the X sits on the reach, a square round a Base that may be long and thin.
  ctx.strokeStyle = colour;
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(at.x - arm, at.y - arm);
  ctx.lineTo(at.x + arm, at.y + arm);
  ctx.moveTo(at.x + arm, at.y - arm);
  ctx.lineTo(at.x - arm, at.y + arm);
  ctx.stroke();
}
