// The Battlefield under the Units: field, grid, terrain, Mission Markers and tokens.
import type { GameView, Point, Terrain } from "../../gen/engine";
import {
  blast_template_inches,
  contest_distance_hundredths,
  marker_radius,
} from "../../gen/limits";
import { terrain_coordinate_abs_max, units_per_inch } from "../../maps/limits";
import { scale_max, toScreen, type Viewport } from "../../maps/page/viewport";
import { markersShown, terrainInDrawOrder } from "./battlefield";
import { type BoardPalette, ownerColours } from "./board-palette";
import { baseOfCircle } from "./base-shape";
import { basePath, circlePath, linePath, radiusPx } from "./draw-shapes";

/** Soft limit: grid lines closer than this are not drawn. */
const grid_gap_px_min = 6;
const hatch_gap_px = 10;
/** Hard limit: the largest footprint's width plus height at the closest zoom. */
const hatch_lines_max = Math.ceil((4 * terrain_coordinate_abs_max * scale_max) / hatch_gap_px) + 1;
/** World units, from the centre: where a Base starts to contest a Mission Marker (rules 8.9.1). */
const control_radius = marker_radius + contest_distance_hundredths;
/** Wide enough to frame the Entry Edge drawn along it. */
const field_edge_px = 6;
/** Soft limits: grid scale numbers closer than this are thinned out. A 9px `44"` is that wide. */
const scale_gap_x_px_min = 14;
const scale_gap_y_px_min = 10;
const scale_steps_inches = [1, 2, 5, 10, 20, 50];
/** World units: a Blast Template is `blast_template_inches` across (R-178). */
const storm_template_radius = (blast_template_inches * units_per_inch) / 2;

/** Rules 9.2 step 4 (engine `missions.affinity`): Markers 1 and 3 are Red's, 2 and 4 Blue's. */
const marker_affinities = ["red", "blue", "red", "blue", null] as const;

export function drawField(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  view: GameView,
  grid: boolean,
): void {
  const { width, height } = view.map;
  const origin = toScreen(camera, { x: 0, y: 0 });
  const far = toScreen(camera, { x: width, y: height });
  ctx.fillStyle = palette.field;
  ctx.fillRect(origin.x, origin.y, far.x - origin.x, far.y - origin.y);
  if (grid) drawGrid(ctx, camera, palette, view.map);
  ctx.strokeStyle = palette.field_edge;
  ctx.lineWidth = field_edge_px;
  ctx.strokeRect(origin.x, origin.y, far.x - origin.x, far.y - origin.y);
}

export function drawTerrain(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  view: GameView,
): void {
  for (const { terrain } of terrainInDrawOrder(view.map.terrain, view.removed_terrain ?? [])) {
    drawPiece(ctx, camera, palette, terrain);
  }
}

export function drawMarkers(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  view: GameView,
): void {
  const seatEdge = (owner: number) => ownerColours(palette, view, owner).edge;
  for (const marker of markersShown(view)) {
    // Outline: whose the Marker is by its number. Inside: who Controls it now.
    const affinity = marker_affinities[view.markers.indexOf(marker)];
    const held =
      marker.controller === null ? null : ownerColours(palette, view, marker.controller).fill;
    circlePath(ctx, camera, marker.position, radiusPx(camera, marker_radius));
    // Uncontrolled, an Activated Marker keeps a faint fill and a Deactivated one stays empty.
    if (held !== null || marker.activated) {
      ctx.globalAlpha = held === null ? 0.25 : 0.7;
      ctx.fillStyle = held ?? palette.hint;
      ctx.fill();
      ctx.globalAlpha = 1;
    }
    ctx.lineWidth = 3;
    ctx.setLineDash(marker.activated ? [] : [4, 3]);
    ctx.strokeStyle = affinity ? palette.seat[affinity].edge : palette.hint;
    ctx.stroke();
  }
  ctx.setLineDash([]);
  ctx.lineWidth = 2;
  for (const token of view.tokens ?? []) {
    ctx.strokeStyle = seatEdge(token.owner);
    basePath(ctx, camera, token.circle.centre, baseOfCircle(token.circle), token.circle.facing);
    ctx.stroke();
    if (token.kind !== "psionic_storm") continue;
    // The Blast Template it sets at the End of each Phase.
    ctx.setLineDash([6, 4]);
    circlePath(ctx, camera, token.circle.centre, radiusPx(camera, storm_template_radius));
    ctx.stroke();
    ctx.setLineDash([]);
  }
}

/** Around the Mission Markers on the table, and the spots of a Deployment Card being drafted. */
export function drawControlAreas(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  view: GameView,
  preview: readonly Point[],
): void {
  const ring = (at: Point, colour: string) => {
    ctx.strokeStyle = colour;
    circlePath(ctx, camera, at, control_radius * camera.scale);
    ctx.stroke();
  };
  ctx.lineWidth = 1.5;
  ctx.setLineDash([3, 3]);
  for (const { position, controller } of markersShown(view)) {
    const owner = controller === null ? null : ownerColours(palette, view, controller);
    ring(position, owner?.edge ?? palette.hint);
  }
  for (const position of preview) ring(position, palette.hint);
  ctx.setLineDash([]);
}

/** Inches along the top and left edges; they stay on the canvas when an edge is panned off. */
export function drawGridScale(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  map: { width: number; height: number },
): void {
  const inch_px = units_per_inch * camera.scale;
  const stepFor = (gap_px: number) => scale_steps_inches.find((each) => each * inch_px >= gap_px);
  const origin = toScreen(camera, { x: 0, y: 0 });
  ctx.fillStyle = palette.text;
  ctx.font = "9px sans-serif";
  ctx.textBaseline = "middle";
  ctx.textAlign = "center";
  const top = Math.max(origin.y - 10, 8);
  const across = stepFor(scale_gap_x_px_min);
  for (let inch = across ?? 0; across && inch * units_per_inch <= map.width; inch += across) {
    ctx.fillText(`${inch}"`, origin.x + inch * inch_px, top);
  }
  ctx.textAlign = "right";
  const left = Math.max(origin.x - 5, 20);
  const down = stepFor(scale_gap_y_px_min);
  for (let inch = down ?? 0; down && inch * units_per_inch <= map.height; inch += down) {
    ctx.fillText(`${inch}"`, left, origin.y + inch * inch_px);
  }
}

/** Lines every half inch, stronger each inch; thinned out when they would crowd. */
function drawGrid(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  map: GameView["map"],
): void {
  if (units_per_inch * camera.scale < grid_gap_px_min) return;
  const half = units_per_inch / 2;
  const step = half * camera.scale >= grid_gap_px_min ? half : units_per_inch;
  ctx.lineWidth = 1;
  const line = (a: Point, b: Point) => {
    const from = toScreen(camera, a);
    const to = toScreen(camera, b);
    ctx.moveTo(from.x, from.y);
    ctx.lineTo(to.x, to.y);
  };
  // One stroke per colour. The grid tokens are opaque, so crossings look as with a stroke per line.
  for (const on_inch of [false, true]) {
    ctx.beginPath();
    for (let x = 0; x <= map.width; x += step) {
      if ((x % units_per_inch === 0) === on_inch) line({ x, y: 0 }, { x, y: map.height });
    }
    for (let y = 0; y <= map.height; y += step) {
      if ((y % units_per_inch === 0) === on_inch) line({ x: 0, y }, { x: map.width, y });
    }
    ctx.strokeStyle = on_inch ? palette.grid_inch : palette.grid;
    ctx.stroke();
  }
}

function drawPiece(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  piece: Terrain,
): void {
  const colour = palette.kind[piece.kind];
  linePath(ctx, camera, piece.footprint);
  ctx.closePath();
  ctx.globalAlpha = piece.kind === "grass" ? 0.15 : 0.3;
  ctx.fillStyle = colour;
  ctx.fill();
  ctx.globalAlpha = 1;
  ctx.strokeStyle = colour;
  ctx.lineWidth = 1.5;
  ctx.stroke();
  if (piece.kind === "ramp") hatch(ctx, camera, piece.footprint);
  ctx.strokeStyle = palette.access;
  ctx.lineWidth = 4;
  for (const access of piece.access_points) {
    linePath(ctx, camera, [access.a, access.b]);
    ctx.stroke();
  }
}

/** Diagonal lines across the footprint, in the current stroke colour. */
function hatch(ctx: CanvasRenderingContext2D, camera: Viewport, footprint: Point[]): void {
  const corners = footprint.map((point) => toScreen(camera, point));
  const left = Math.min(...corners.map((corner) => corner.x));
  const right = Math.max(...corners.map((corner) => corner.x));
  const top = Math.min(...corners.map((corner) => corner.y));
  const height = Math.max(...corners.map((corner) => corner.y)) - top;
  ctx.save();
  linePath(ctx, camera, footprint);
  ctx.closePath();
  ctx.clip();
  ctx.lineWidth = 1;
  ctx.beginPath();
  const count = Math.ceil((right - left + height) / hatch_gap_px);
  if (count > hatch_lines_max) throw new Error(`${count} hatch lines: camera out of range`);
  for (let line = 0; line < count; line++) {
    const x = left + line * hatch_gap_px;
    ctx.moveTo(x, top);
    ctx.lineTo(x - height, top + height);
  }
  ctx.stroke();
  ctx.restore();
}
