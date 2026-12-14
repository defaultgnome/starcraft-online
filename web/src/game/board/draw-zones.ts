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
  const tinted = zones.map((each) => {
    // The Colour is known from the card; the seat tint waits until a seat holds it.
    const seat = each.owner === null ? undefined : palette.seat?.[seatOf(each.colour, each.owner)];
    return { ...each, tint: (mode === "drafted" ? seat?.fill : seat?.edge) ?? palette.hint };
  });
  ctx.shadowBlur = style.glow_px;
  // One path per tint, filled once: overlapping zones read as one layer. Stacked: outlines only.
  for (const tint of stacked ? [] : new Set(tinted.map((each) => each.tint))) {
    ctx.beginPath();
    for (const { zone } of tinted.filter((each) => each.tint === tint)) {
      const min = toScreen(camera, zone.min);
      const max = toScreen(camera, zone.max);
      ctx.rect(min.x, min.y, max.x - min.x, max.y - min.y);
    }
    ctx.shadowColor = tint;
    ctx.globalAlpha = style.fill_alpha;
    ctx.fillStyle = tint;
    ctx.fill();
    ctx.globalAlpha = 1;
  }
  for (const { colour, owner, edge, zone, tint } of tinted) {
    ctx.shadowColor = tint;
    ctx.strokeStyle = tint;
    if (stacked) {
      const min = toScreen(camera, zone.min);
      const max = toScreen(camera, zone.max);
      ctx.strokeRect(min.x, min.y, max.x - min.x, max.y - min.y);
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
