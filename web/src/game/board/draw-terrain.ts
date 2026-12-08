// The Battlefield under the Units: field, grid, terrain, Mission Markers and tokens.
import type { GameView, Point, Terrain } from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { terrainInDrawOrder } from "./battlefield";
import { type BoardPalette, seatOf } from "./board-palette";
import { circlePath, linePath, radiusPx } from "./draw-shapes";

const inch = 100;
/** Soft limit: grid lines closer than this are not drawn. */
const grid_gap_px_min = 6;
const hatch_gap_px = 10;
/** Hard limit: a canvas is never this many hatch gaps across. */
const hatch_lines_max = 4096;
/** World units: a Mission Marker is drawn as a ring of one inch radius. */
const marker_radius = 100;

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
  ctx.lineWidth = 2;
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
  const seatEdge = (owner: number) =>
    palette.seat[seatOf(view.players?.[owner]?.colour ?? null, owner)].edge;
  ctx.lineWidth = 2;
  for (const marker of view.markers ?? []) {
    if (!marker.on_battlefield) continue;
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
    circlePath(ctx, camera, token.circle.centre, radiusPx(camera, token.circle.radius));
    ctx.stroke();
  }
}

/** Lines every half inch, stronger each inch; thinned out when they would crowd. */
function drawGrid(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: BoardPalette,
  map: GameView["map"],
): void {
  if (inch * camera.scale < grid_gap_px_min) return;
  const half = inch / 2;
  const step = half * camera.scale >= grid_gap_px_min ? half : inch;
  ctx.lineWidth = 1;
  const line = (a: Point, b: Point, on_inch: boolean) => {
    ctx.strokeStyle = on_inch ? palette.grid_inch : palette.grid;
    linePath(ctx, camera, [a, b]);
    ctx.stroke();
  };
  for (let x = 0; x <= map.width; x += step) {
    line({ x, y: 0 }, { x, y: map.height }, x % inch === 0);
  }
  for (let y = 0; y <= map.height; y += step) {
    line({ x: 0, y }, { x: map.width, y }, y % inch === 0);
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
  const count = Math.min(Math.ceil((right - left + height) / hatch_gap_px), hatch_lines_max);
  for (let line = 0; line < count; line++) {
    const x = left + line * hatch_gap_px;
    ctx.moveTo(x, top);
    ctx.lineTo(x - height, top + height);
  }
  ctx.stroke();
  ctx.restore();
}
