// Paints preview shapes on the map canvas; colours come from the palette (CSS variables).
import type { CanvasOverlay } from "../page/draw";
import type { Palette } from "../page/palette";
import { toScreen, type Viewport } from "../page/viewport";
import type { Shape, ShapeRole } from "./shapes";

const disc_px_min = 5;
const dash_px = [6, 4];

export function shapesOverlay(id: string, shapes: readonly Shape[]): CanvasOverlay {
  return {
    id,
    draw(ctx, view, palette) {
      for (const shape of shapes) drawShape(ctx, view, palette, shape);
      ctx.setLineDash([]);
      ctx.globalAlpha = 1;
    },
  };
}

function colourOf(palette: Palette, role: ShapeRole): string {
  switch (role) {
    case "closure":
    case "portal_unusable":
    case "sight_blocked":
    case "blocker":
      return palette.bad;
    case "portal_usable":
    case "sight_clear":
      return palette.ok;
    case "edge":
      return palette.text;
    case "wall":
    case "cover":
      return palette.hint;
    case "viewpoint":
      return palette.selection;
  }
}

function drawShape(
  ctx: CanvasRenderingContext2D,
  view: Viewport,
  palette: Palette,
  shape: Shape,
): void {
  const colour = colourOf(palette, shape.role);
  ctx.strokeStyle = colour;
  ctx.fillStyle = colour;
  ctx.globalAlpha = 1;
  ctx.setLineDash(shape.role === "portal_unusable" ? dash_px : []);
  ctx.lineWidth = shape.role === "closure" || shape.role.startsWith("sight") ? 3 : 2;
  ctx.beginPath();
  if (shape.kind === "line") {
    const a = toScreen(view, shape.a);
    const b = toScreen(view, shape.b);
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.stroke();
  } else if (shape.kind === "outline") {
    shape.points.forEach((point, index) => {
      const p = toScreen(view, point);
      if (index === 0) ctx.moveTo(p.x, p.y);
      else ctx.lineTo(p.x, p.y);
    });
    ctx.closePath();
    ctx.globalAlpha = 0.25;
    ctx.fill();
    ctx.globalAlpha = 1;
    ctx.stroke();
  } else {
    const centre = toScreen(view, shape.centre);
    ctx.arc(centre.x, centre.y, Math.max(shape.radius * view.scale, disc_px_min), 0, 2 * Math.PI);
    ctx.globalAlpha = 0.4;
    ctx.fill();
    ctx.globalAlpha = 1;
    ctx.stroke();
  }
}
