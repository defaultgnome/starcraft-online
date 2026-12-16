// What the engine answered, drawn over the board: shading, move preview, sight and ruler.
import { byId } from "../../data/ids";
import type {
  Base,
  BlastCover,
  GameView,
  Model,
  Point,
  Shading,
  Unit,
  Zone,
} from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { baseReach } from "./base-shape";
import type { BoardPalette } from "./board-palette";
import type {
  CasualtyMarks,
  DeployPick,
  MovePreview,
  Readout,
  RulerReading,
  Sight,
  Spot,
} from "./board-state";
import { basePath, circlePath, label, linePath, radiusPx } from "./draw-shapes";
import { inchLabel } from "./ruler";
import { shadingCanvas } from "./shading-mask";

const shading_alpha = 0.35;
const dash_px = [6, 4];
const tick_px = 5;
const edge_px = 6;
const readout_row_px = 16;
// Half a ring petal and a gap: the text passes below the right petal and beside the bottom one.
const readout_clear_px = 24;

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
    const base = preview.summoned ?? leader.base;
    ghost(ctx, camera, move.to, base, move.facing ?? leader.facing, colour);
  }
  const refused = refusedOf(unit, preview);
  for (const spot of followers) {
    const model = unit.models[spot.model];
    if (spot.at === null || model === undefined) continue;
    if (refused.some((hand) => hand.model === spot.model)) continue;
    const tint = spot.in_coherency ? colour : palette.bad;
    ghost(ctx, camera, spot.at, model.base, spot.facing, tint);
  }
  for (const { model, at, facing } of refused) {
    const placed = unit.models[model];
    if (placed === undefined) continue;
    const turned = facing ?? move.facing ?? placed.facing;
    ghost(ctx, camera, at, placed.base, turned, palette.bad);
  }
  // ponytail: one verdict for the whole set, so every Model reads bad together; per-Model red
  // needs a per-Model engine verdict.
  for (const { model, at } of preview.placed) {
    const stood = unit.models[model];
    // A Model still where it stood was not put there by hand.
    if (stood === undefined || (stood.position.x === at.x && stood.position.y === at.y)) continue;
    pin(ctx, camera, palette, at, baseReach(stood.base));
  }
  for (const index of lost) {
    const model = unit.models[index];
    const at = followers.find((spot) => spot.model === index)?.at;
    if (model !== undefined)
      cross(ctx, camera, { ...model, position: at ?? model.position }, palette.bad);
  }
}

/**
 * Hand-placed Models the engine has not taken yet, drawn red. A Model still where it stood was
 * not put there by hand.
 */
export function refusedOf(unit: Unit, { manual, placed }: MovePreview): MovePreview["placed"] {
  if (manual.length > 0) return [];
  return placed.filter(({ model, at }) => {
    const stood = unit.models[model]?.position;
    return stood !== undefined && (stood.x !== at.x || stood.y !== at.y);
  });
}

/** The Base of what is pushed aside, where the player would set it. */
export function drawSpot(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  spot: Spot,
): void {
  ghost(ctx, camera, spot.at, spot.base, spot.facing, spot.bad ? palette.bad : palette.ok);
}

/** The staged move's distance, below and right of the ghost, between the ring's petals. */
export function drawReadout(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  at: Point,
  radius: number,
  { lines, bad }: Readout,
): void {
  const screen = toScreen(camera, at);
  const off = Math.max(radiusPx(camera, radius) + 8, readout_clear_px);
  const left = screen.x + off;
  ctx.font = "12px sans-serif";
  ctx.textAlign = "left";
  ctx.textBaseline = "middle";
  const width = Math.max(...lines.map((line) => ctx.measureText(line).width));
  const top = screen.y + off;
  ctx.globalAlpha = 0.8;
  ctx.fillStyle = palette.field;
  ctx.fillRect(left - 4, top - 2, width + 8, lines.length * readout_row_px + 4);
  ctx.globalAlpha = 1;
  ctx.fillStyle = bad ? palette.bad : palette.text;
  lines.forEach((line, row) => {
    ctx.fillText(line, left, top + (row + 0.5) * readout_row_px);
  });
}

/** A small mark on the top of a ghost the player put down by hand. */
function pin(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  at: Point,
  radius: number,
): void {
  const screen = toScreen(camera, at);
  ctx.beginPath();
  ctx.arc(screen.x, screen.y - radiusPx(camera, radius), 3, 0, Math.PI * 2);
  ctx.fillStyle = palette.selection;
  ctx.fill();
  ctx.strokeStyle = palette.field;
  ctx.lineWidth = 1;
  ctx.stroke();
}

export function drawDeployPick(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  view: GameView,
  { edges, reach, zones, ghost: spot }: DeployPick,
): void {
  ctx.strokeStyle = palette.ok;
  ctx.lineWidth = edge_px;
  for (const { a, b } of edges) {
    linePath(ctx, camera, [a, b]);
    ctx.stroke();
  }
  if (reach !== null) {
    // The same Speed from anywhere along each line the Leading Model starts on.
    ctx.save();
    clipOut(ctx, camera, zones);
    clipToGround(ctx, camera, view, reach.inset);
    // One path, one fill: overlapping capsules are shaded once.
    // ponytail: shades legal centres; the move preview grows its shading by the Base
    // (grownShading). Grow by the Base if players read the gap as wrong.
    ctx.beginPath();
    for (const { a, b } of reach.lines) {
      capsuleRing(a, b, reach.distance).forEach((point, index) => {
        const { x, y } = toScreen(camera, point);
        if (index === 0) ctx.moveTo(x, y);
        else ctx.lineTo(x, y);
      });
      ctx.closePath();
    }
    ctx.globalAlpha = shading_alpha;
    ctx.fillStyle = palette.reach;
    ctx.fill();
    ctx.restore();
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

/** Keeps what is drawn next out of each of `zones`. */
function clipOut(ctx: CanvasRenderingContext2D, camera: Viewport, zones: readonly Zone[]): void {
  // One clip per zone: they intersect, where one even-odd path would reopen an overlap.
  const far_px = 1e6;
  for (const { box } of zones) {
    const min = toScreen(camera, box.min);
    const max = toScreen(camera, box.max);
    ctx.beginPath();
    ctx.rect(-far_px, -far_px, 2 * far_px, 2 * far_px);
    ctx.rect(min.x, min.y, max.x - min.x, max.y - min.y);
    ctx.clip("evenodd");
  }
}

/** Keeps what is drawn next on the battlefield, `inset` from its edge, and out of its walls. */
// ponytail: walls by their footprint, not grown by the Base, and an IMPASSABLE platform stays
// shaded (telling one needs the engine's `isImpassable`). The engine still refuses both.
function clipToGround(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  { map, removed_terrain }: GameView,
  inset: number,
): void {
  const min = toScreen(camera, { x: inset, y: inset });
  const max = toScreen(camera, { x: map.width - inset, y: map.height - inset });
  ctx.beginPath();
  ctx.rect(min.x, min.y, max.x - min.x, max.y - min.y);
  ctx.clip();
  const far_px = 1e6;
  for (const [index, { kind, size, footprint }] of map.terrain.entries()) {
    if (kind !== "wall" || size < 2 || removed_terrain?.includes(index)) continue;
    ctx.beginPath();
    ctx.rect(-far_px, -far_px, 2 * far_px, 2 * far_px);
    footprint.forEach((point, corner) => {
      const { x, y } = toScreen(camera, point);
      if (corner === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    });
    ctx.closePath();
    ctx.clip("evenodd");
  }
}

/** The outline of the points within `radius` of the segment a-b. */
function capsuleRing(a: Point, b: Point, radius: number): Point[] {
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
  return ring;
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

/** Green rings on the Models that may be removed; the picked ones are crossed out in red. */
export function drawCasualties(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  units: readonly Unit[],
  { unit, legal, picked }: CasualtyMarks,
): void {
  const models = byId(units, unit)?.models ?? [];
  ctx.lineWidth = 3;
  for (const [index, model] of models.entries()) {
    const gone = picked.includes(index);
    if (!gone && !legal.includes(index)) continue;
    ctx.strokeStyle = gone ? palette.bad : palette.ok;
    basePath(ctx, camera, model.position, model.base, model.facing, 4);
    ctx.stroke();
    if (!gone) continue;
    const { x, y } = toScreen(camera, model.position);
    const arm = radiusPx(camera, baseReach(model.base)) * Math.SQRT1_2;
    ctx.beginPath();
    for (const side of [arm, -arm]) {
      ctx.moveTo(x - arm, y - side);
      ctx.lineTo(x + arm, y + side);
    }
    ctx.stroke();
  }
}

export function drawSight(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  units: readonly Unit[],
  sight: Sight,
  sight_target: number | null,
): void {
  const observer = byId(units, sight.observer);
  if (observer === undefined) return;
  for (const { unit: id, seen } of sight.targets) {
    const target = byId(units, id);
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
