// Each Entry Edge and its Zone of Influence, under the Units.
import type { Point } from "../../gen/engine";
import { marker_radius } from "../../gen/limits";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { type BoardPalette, seatOf } from "./board-palette";
import { circlePath, label, linePath, radiusPx } from "./draw-shapes";
import type { ZonesDrawn } from "./zones";

const dash_px = [6, 4];
const styles = {
  placed: { fill_alpha: 0.12, line_px: 2, glow_px: 0, dash: [] },
  preview: { fill_alpha: 0.12, line_px: 2, glow_px: 0, dash: dash_px },
  // A card being chosen from has to stand out: the saturated seat colour, glowing.
  drafted: { fill_alpha: 0.4, line_px: 6, glow_px: 18, dash: [] },
} as const;

/** A preview or a drafted card also marks where the Mission Markers would lie. */
export function drawZones(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  palette: { hint: string; seat?: BoardPalette["seat"] },
  { zones, markers, stacked = false }: ZonesDrawn,
  mode: keyof typeof styles,
): void {
  const style = styles[mode];
  ctx.lineWidth = style.line_px;
  ctx.setLineDash([...style.dash]);
  for (const { colour, owner, edge, zone } of zones) {
    // The Colour is known from the card; the seat tint waits until a seat holds it.
    const seat = owner === null ? undefined : palette.seat?.[seatOf(colour, owner)];
    const tint = (mode === "drafted" ? seat?.fill : seat?.edge) ?? palette.hint;
    const min = toScreen(camera, zone.min);
    const max = toScreen(camera, zone.max);
    ctx.shadowColor = tint;
    ctx.shadowBlur = style.glow_px;
    ctx.strokeStyle = tint;
    if (stacked) ctx.strokeRect(min.x, min.y, max.x - min.x, max.y - min.y);
    else {
      ctx.globalAlpha = style.fill_alpha;
      ctx.fillStyle = tint;
      ctx.fillRect(min.x, min.y, max.x - min.x, max.y - min.y);
      ctx.globalAlpha = 1;
    }
    linePath(ctx, camera, [edge.a, edge.b]);
    ctx.stroke();
    if (owner === null && !stacked) label(ctx, camera, centre(zone.min, zone.max), colour, tint, 0);
  }
  if (mode !== "placed") {
    ctx.lineWidth = 2;
    ctx.setLineDash(dash_px);
    ctx.shadowColor = palette.hint;
    ctx.shadowBlur = style.glow_px;
    for (const marker of markers) {
      circlePath(ctx, camera, marker, radiusPx(camera, marker_radius));
      ctx.strokeStyle = palette.hint;
      ctx.stroke();
    }
  }
  ctx.shadowBlur = 0;
  ctx.setLineDash([]);
}

function centre(a: Point, b: Point): Point {
  return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
}
