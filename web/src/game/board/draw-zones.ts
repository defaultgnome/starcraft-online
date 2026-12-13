// Each Entry Edge and its Zone of Influence, under the Units.
import type { Point } from "../../gen/engine";
import { units_per_inch } from "../../maps/limits";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { type BoardPalette, seatOf } from "./board-palette";
import { circlePath, label, linePath, radiusPx } from "./draw-shapes";
import type { ZonesDrawn } from "./zones";

const fill_alpha = 0.12;
const dash_px = [6, 4];
/** World units: a previewed Mission Marker is a ring of one inch radius. */
const marker_radius = units_per_inch;

/** A preview is dashed and also marks where the Mission Markers would lie. */
export function drawZones(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: { hint: string; seat?: BoardPalette["seat"] },
  { zones, markers }: ZonesDrawn,
  preview: boolean,
): void {
  ctx.lineWidth = 2;
  ctx.setLineDash(preview ? dash_px : []);
  for (const { colour, owner, edge, zone } of zones) {
    // The Colour is known from the card; the seat tint waits until a seat holds it.
    const seat = owner === null ? undefined : palette.seat?.[seatOf(colour, owner)];
    const tint = seat?.edge ?? palette.hint;
    const min = toScreen(camera, zone.min);
    const max = toScreen(camera, zone.max);
    ctx.globalAlpha = fill_alpha;
    ctx.fillStyle = tint;
    ctx.fillRect(min.x, min.y, max.x - min.x, max.y - min.y);
    ctx.globalAlpha = 1;
    ctx.strokeStyle = tint;
    linePath(ctx, camera, [edge.a, edge.b]);
    ctx.stroke();
    if (owner === null) label(ctx, camera, centre(zone.min, zone.max), colour, tint, 0);
  }
  if (preview) {
    for (const marker of markers) {
      circlePath(ctx, camera, marker, radiusPx(camera, marker_radius));
      ctx.strokeStyle = palette.hint;
      ctx.stroke();
    }
  }
  ctx.setLineDash([]);
}

function centre(a: Point, b: Point): Point {
  return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
}
