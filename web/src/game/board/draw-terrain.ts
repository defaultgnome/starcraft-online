// The Battlefield under the Units: field, grid, terrain, Mission Markers and tokens.
import type { GameView, Point, Terrain } from "../../gen/engine";
import {
  blast_template_inches,
  contest_distance_hundredths,
  marker_radius as marker_base_radius,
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
const control_radius = marker_base_radius + contest_distance_hundredths;
/** Wide enough to frame the Entry Edge drawn along it. */
const field_edge_px = 6;
/** Soft limit: grid scale numbers closer than this are thinned out. */
const scale_gap_px_min = 16;
const scale_steps_inches = [1, 2, 5, 10, 20, 50];
/** World units: a Mission Marker is drawn as a ring of one inch radius. */
const marker_radius = units_per_inch;
/** World units: a Blast Template is `blast_template_inches` across (R-178). */
const storm_template_radius = (blast_template_inches * units_per_inch) / 2;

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
  ctx.lineWidth = 2;
  for (const marker of markersShown(view)) {
    const colour = marker.controller === null ? palette.hint : seatEdge(marker.controller);
    circlePath(ctx, camera, marker.position, radiusPx(camera, marker_radius));
    if (marker.activated) {
      ctx.globalAlpha = 0.4;
      ctx.fillStyle = colour;
      ctx.fill();
      ctx.globalAlpha = 1;
    }
    ctx.strokeStyle = colour;
    ctx.stroke();
  }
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

export function drawControlAreas(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  view: GameView,
): void {
  ctx.lineWidth = 1.5;
  ctx.setLineDash([3, 3]);
  for (const marker of markersShown(view)) {
    const owner = marker.controller;
    ctx.strokeStyle = owner === null ? palette.hint : ownerColours(palette, view, owner).edge;
    circlePath(ctx, camera, marker.position, control_radius * camera.scale);
    ctx.stroke();
  }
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
  const step = scale_steps_inches.find((inches) => inches * inch_px >= scale_gap_px_min);
  if (step === undefined) return;
  const origin = toScreen(camera, { x: 0, y: 0 });
  ctx.fillStyle = palette.text;
  ctx.font = "9px sans-serif";
  ctx.textBaseline = "middle";
  ctx.textAlign = "center";
  const top = Math.max(origin.y - 10, 8);
  for (let inch = step; inch * units_per_inch <= map.width; inch += step) {
    ctx.fillText(`${inch}"`, origin.x + inch * inch_px, top);
  }
  ctx.textAlign = "right";
  const left = Math.max(origin.x - 5, 20);
  for (let inch = step; inch * units_per_inch <= map.height; inch += step) {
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
