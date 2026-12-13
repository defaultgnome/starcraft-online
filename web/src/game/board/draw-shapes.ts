// Canvas primitives the board's layers share. Points are world units, sizes are CSS px.
import type { Base, Point } from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { baseHalfWidth, spinesOf } from "./base-shape";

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

/**
 * The outline of a Base at `at`, facing `facing`: a circle, a capsule (an oval) or two capsules
 * (a cross) in one path, so `fill` merges the arms. `grow_px` widens it on screen, for rings. The
 * spine ends are worked out in world units and mapped through the camera, so there is no rotation
 * to turn the wrong way.
 */
export function basePath(
  ctx: CanvasRenderingContext2D,
  camera: Viewport,
  at: Point,
  base: Base,
  facing: number,
  grow_px = 0,
): void {
  const radius = radiusPx(camera, baseHalfWidth(base)) + grow_px;
  if ("circle" in base) {
    circlePath(ctx, camera, at, radius);
    return;
  }
  ctx.beginPath();
  for (const spine of spinesOf(base, at, facing)) {
    const a = toScreen(camera, spine.a);
    const b = toScreen(camera, spine.b);
    const heading = Math.atan2(b.y - a.y, b.x - a.x);
    const quarter = Math.PI / 2;
    const start = heading - quarter;
    // Round the far end from one side to the other, then the near end back.
    ctx.moveTo(b.x + radius * Math.cos(start), b.y + radius * Math.sin(start));
    ctx.arc(b.x, b.y, radius, start, heading + quarter);
    ctx.arc(a.x, a.y, radius, heading + quarter, heading + 3 * quarter);
    ctx.closePath();
  }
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
  font = "11px sans-serif",
): void {
  const screen = toScreen(camera, at);
  ctx.fillStyle = colour;
  ctx.font = font;
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillText(text, screen.x, screen.y - lift_px);
}
