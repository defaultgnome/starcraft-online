// Draws the battlefield and its pieces on a 2D canvas. Everything here is screen-space drawing:
// the world is mapped through the viewport, colours come from the palette.
import { byId } from "../../data/ids";
import { cyclic } from "../editor/assert";
import { centroid, normalizeFootprint } from "../editor/geometry";
import { splitConvex } from "../editor/split";
import { effectiveSize } from "../editor/stack";
import type { EditorState, Piece, PieceId } from "../editor/state";
import type { Problem } from "../editor/validate";
import { wallCorners } from "../editor/wall";
import type { Point, Segment } from "../schema";
import type { AccessRef, Gesture } from "./interaction";
import type { Palette } from "./palette";
import { edgeRuns } from "./shared-edges";
import { toScreen, type Viewport, visibleGridStep } from "./viewport";

/** T5 hook: a layer drawn above the pieces and below the selection. */
export interface CanvasOverlay {
  id: string;
  draw(ctx: CanvasRenderingContext2D, view: Viewport, palette: Palette): void;
}

export interface Scene {
  /** The state to draw: the preview while a drag is running. */
  state: EditorState;
  selection: readonly PieceId[];
  access_selected: AccessRef | null;
  gesture: Gesture;
  problems: readonly Problem[];
  /** World units between the snap lines the player chose. */
  grid: number;
  /** The running drag would be refused: draw it in the problem colour. */
  refused: boolean;
}

const inch = 100;
const dash_px = [5, 4];
const texture_px_per_inch = 100;

/** A loaded map picture by name, or null while it loads or when it is missing. */
export type ArtLookup = (name: string) => CanvasImageSource | null;

/** `ctx` is already scaled for the device pixel ratio; sizes are CSS px. */
export function drawMap(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  scene: Scene,
  size: { width: number; height: number },
  overlays: readonly CanvasOverlay[],
  art: ArtLookup,
): void {
  ctx.clearRect(0, 0, size.width, size.height);
  ctx.fillStyle = palette.background;
  ctx.fillRect(0, 0, size.width, size.height);
  drawField(ctx, view, palette, scene, art);
  const ordered = [...scene.state.pieces].sort(
    (p, q) => effectiveSize(scene.state, p.id) - effectiveSize(scene.state, q.id),
  );
  for (const piece of ordered) drawPiece(ctx, view, palette, scene.state, piece, art);
  for (const piece of ordered) drawLabel(ctx, view, palette, scene.state, piece);
  for (const piece of scene.state.pieces) {
    drawAccessPoints(ctx, view, palette, piece, scene.access_selected);
  }
  drawProblems(ctx, view, palette, scene);
  for (const overlay of overlays) overlay.draw(ctx, view, palette);
  drawSelection(ctx, view, palette, scene);
  drawGesture(ctx, view, palette, scene);
}

function drawField(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  scene: Scene,
  art: ArtLookup,
): void {
  const state = scene.state;
  const origin = toScreen(view, { x: 0, y: 0 });
  const far = toScreen(view, { x: state.width, y: state.height });
  ctx.fillStyle = palette.field;
  ctx.fillRect(origin.x, origin.y, far.x - origin.x, far.y - origin.y);
  const background = state.art === null ? null : art(state.art);
  if (background !== null) {
    ctx.drawImage(background, origin.x, origin.y, far.x - origin.x, far.y - origin.y);
  }
  drawGrid(ctx, view, palette, scene);
  ctx.strokeStyle = palette.field_edge;
  ctx.lineWidth = 2;
  ctx.setLineDash([]);
  ctx.strokeRect(origin.x, origin.y, far.x - origin.x, far.y - origin.y);
}

/** Lines at the chosen step, stronger each inch; thinned out when they would crowd. */
function drawGrid(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  scene: Scene,
): void {
  const state = scene.state;
  const step = visibleGridStep(scene.grid, view.scale);
  if (step === null) return;
  ctx.lineWidth = 1;
  ctx.setLineDash([]);
  for (let x = 0; x <= state.width; x += step) {
    gridLine(ctx, view, palette, { x, y: 0 }, { x, y: state.height }, x % inch === 0);
  }
  for (let y = 0; y <= state.height; y += step) {
    gridLine(ctx, view, palette, { x: 0, y }, { x: state.width, y }, y % inch === 0);
  }
}

function gridLine(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  from: Point,
  to: Point,
  on_inch: boolean,
): void {
  ctx.strokeStyle = on_inch ? palette.grid_inch : palette.grid;
  const a = toScreen(view, from);
  const b = toScreen(view, to);
  ctx.beginPath();
  ctx.moveTo(a.x, a.y);
  ctx.lineTo(b.x, b.y);
  ctx.stroke();
}

function pathOf(ctx: CanvasRenderingContext2D, view: Viewport, points: readonly Point[]): void {
  ctx.beginPath();
  points.forEach((point, index) => {
    const p = toScreen(view, point);
    if (index === 0) ctx.moveTo(p.x, p.y);
    else ctx.lineTo(p.x, p.y);
  });
  ctx.closePath();
}

function drawPiece(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  state: EditorState,
  piece: Piece,
  art: ArtLookup,
): void {
  const colour = palette.kind[piece.kind];
  pathOf(ctx, view, piece.footprint);
  const texture = piece.art === null ? null : art(piece.art);
  const pattern = texture === null ? null : ctx.createPattern(texture, "repeat");
  if (pattern !== null) {
    // ponytail: fixed picture px per inch, tiled from the battlefield corner; add a scale field
    // to the map if pictures need to be drawn larger or smaller.
    const origin = toScreen(view, { x: 0, y: 0 });
    const scale = (view.scale * inch) / texture_px_per_inch;
    pattern.setTransform(new DOMMatrix([scale, 0, 0, scale, origin.x, origin.y]));
    ctx.fillStyle = pattern;
    ctx.fill();
  } else {
    ctx.globalAlpha = 0.3;
    ctx.fillStyle = colour;
    ctx.fill();
    ctx.globalAlpha = 1;
  }
  ctx.strokeStyle = colour;
  ctx.lineWidth = 1.5;
  const mates =
    piece.group === null
      ? []
      : state.pieces.filter((other) => other.group === piece.group && other.id !== piece.id);
  const others = mates.flatMap(edgesOf);
  piece.footprint.forEach((a, index) => {
    strokeEdge(ctx, view, { a, b: cyclic(piece.footprint, index + 1) }, others);
  });
  ctx.setLineDash([]);
}

/** Shared stretches dashed, the rest solid. */
function strokeEdge(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  edge: Segment,
  others: readonly Segment[],
): void {
  const along = (t: number): Point => ({
    x: edge.a.x + (edge.b.x - edge.a.x) * t,
    y: edge.a.y + (edge.b.y - edge.a.y) * t,
  });
  for (const run of edgeRuns(edge, others)) {
    const from = toScreen(view, along(run.from));
    const to = toScreen(view, along(run.to));
    ctx.setLineDash(run.shared ? dash_px : []);
    ctx.globalAlpha = run.shared ? 0.5 : 1;
    ctx.beginPath();
    ctx.moveTo(from.x, from.y);
    ctx.lineTo(to.x, to.y);
    ctx.stroke();
  }
  ctx.globalAlpha = 1;
}

function edgesOf(piece: Piece): Segment[] {
  return piece.footprint.map((a, index) => ({ a, b: cyclic(piece.footprint, index + 1) }));
}

function drawLabel(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  state: EditorState,
  piece: Piece,
): void {
  const centre = toScreen(view, centroid(piece.footprint));
  const effective = effectiveSize(state, piece.id);
  const label = piece.on === null ? `${piece.size}` : `${piece.size} = ${effective}`;
  ctx.fillStyle = palette.text;
  ctx.font = "12px sans-serif";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText(label, centre.x, centre.y);
}

function drawAccessPoints(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  piece: Piece,
  picked: AccessRef | null,
): void {
  ctx.lineWidth = 4;
  ctx.lineCap = "butt";
  ctx.setLineDash([]);
  piece.access_points.forEach((access, index) => {
    const is_picked = picked?.id === piece.id && picked.index === index;
    ctx.strokeStyle = is_picked ? palette.selection : palette.access;
    const a = toScreen(view, access.a);
    const b = toScreen(view, access.b);
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.stroke();
  });
}

function drawProblems(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  scene: Scene,
): void {
  ctx.strokeStyle = palette.bad;
  ctx.lineWidth = 2.5;
  ctx.setLineDash([]);
  const flagged = new Set(scene.problems.map((problem) => problem.piece));
  for (const piece of scene.state.pieces) {
    if (!flagged.has(piece.id)) continue;
    pathOf(ctx, view, piece.footprint);
    ctx.stroke();
  }
}

function drawSelection(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  scene: Scene,
): void {
  ctx.strokeStyle = scene.refused ? palette.bad : palette.selection;
  ctx.lineWidth = 2.5;
  ctx.setLineDash([]);
  for (const id of scene.selection) {
    const piece = byId(scene.state.pieces, id);
    if (piece === undefined) continue;
    pathOf(ctx, view, piece.footprint);
    ctx.stroke();
    ctx.fillStyle = palette.selection;
    for (const vertex of piece.footprint) {
      const p = toScreen(view, vertex);
      ctx.fillRect(p.x - 3, p.y - 3, 6, 6);
    }
  }
}

function drawGesture(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  scene: Scene,
): void {
  const g = scene.gesture;
  ctx.setLineDash(dash_px);
  ctx.lineWidth = 1.5;
  ctx.strokeStyle = palette.selection;
  switch (g.kind) {
    case "polygon":
      drawOutline(ctx, view, palette, g.hover === null ? g.points : [...g.points, g.hover]);
      break;
    case "rectangle": {
      pathOf(ctx, view, rectangleCorners(g.from, g.to));
      ctx.stroke();
      break;
    }
    case "wall": {
      drawOutline(ctx, view, palette, [g.from]);
      if (g.from.x === g.to.x && g.from.y === g.to.y) break;
      pathOf(ctx, view, wallCorners(scene.state, g.from, g.to));
      ctx.strokeStyle = palette.selection;
      ctx.stroke();
      break;
    }
    case "access": {
      const a = toScreen(view, g.from);
      const b = toScreen(view, g.to);
      ctx.strokeStyle = palette.access;
      ctx.beginPath();
      ctx.moveTo(a.x, a.y);
      ctx.lineTo(b.x, b.y);
      ctx.stroke();
      break;
    }
    case "rotate": {
      const centre = toScreen(view, g.center);
      ctx.fillStyle = palette.selection;
      ctx.fillRect(centre.x - 3, centre.y - 3, 6, 6);
      ctx.fillText(`${g.degrees} deg`, centre.x, centre.y - 12);
      break;
    }
    default:
      break;
  }
  ctx.setLineDash([]);
}

function rectangleCorners(from: Point, to: Point): Point[] {
  return [from, { x: to.x, y: from.y }, to, { x: from.x, y: to.y }];
}

/** An open outline being drawn; a concave one also shows where it will be split. */
function drawOutline(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  points: readonly Point[],
): void {
  ctx.beginPath();
  points.forEach((point, index) => {
    const p = toScreen(view, point);
    if (index === 0) ctx.moveTo(p.x, p.y);
    else ctx.lineTo(p.x, p.y);
  });
  ctx.stroke();
  for (const point of points) {
    const p = toScreen(view, point);
    ctx.fillStyle = palette.selection;
    ctx.fillRect(p.x - 2.5, p.y - 2.5, 5, 5);
  }
  const outline = normalizeFootprint(points);
  const parts = outline === null ? null : splitConvex(outline);
  if (parts === null || parts.length < 2) return;
  ctx.strokeStyle = palette.hint;
  for (const part of parts) {
    pathOf(ctx, view, part);
    ctx.stroke();
  }
}
