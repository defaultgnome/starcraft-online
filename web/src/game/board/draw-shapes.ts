// Canvas primitives the board's layers share. Points are world units, sizes are CSS px.
import type { Point } from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";

/** Soft limit: a Base smaller than this on screen is still drawn this big. */
const base_radius_px_min = 3;

export function radiusPx(camera: Viewport, radius_world: number): number {
  return Math.max(radius_world * camera.scale, base_radius_px_min);
}

export function circlePath(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  centre: Point,
  radius_px: number,
): void {
  const at = toScreen(camera, centre);
  ctx.beginPath();
  ctx.arc(at.x, at.y, radius_px, 0, Math.PI * 2);
}

export function linePath(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  points: readonly Point[],
): void {
  ctx.beginPath();
  points.forEach((point, index) => {
    const at = toScreen(camera, point);
    if (index === 0) ctx.moveTo(at.x, at.y);
    else ctx.lineTo(at.x, at.y);
  });
}

export function label(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  at: Point,
  text: string,
  colour: string,
  lift_px: number,
): void {
  const screen = toScreen(camera, at);
  ctx.fillStyle = colour;
  ctx.font = "11px sans-serif";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText(text, screen.x, screen.y - lift_px);
}
