// Screen/world mapping for the canvas. World units are 1/100 inch; screen units are CSS px.

import { assert } from "../editor/assert";

export interface Viewport {
  /** CSS px per world unit. */
  scale: number;
  offset_x: number;
  offset_y: number;
}

/** Soft limits: zoom is clamped to this range of px per unit. */
export const scale_min = 0.005;
export const scale_max = 2;

/** Soft limit: grid lines closer than this are thinned out. */
const grid_gap_px_min = 2;
/** Soft limit: thinned lines never sit further apart than an inch, in world units. */
const grid_step_units_max = 100;

export function fitViewport(
  width: number,
  height: number,
  canvas_w: number,
  canvas_h: number,
  margin_px: number,
): Viewport {
  const room_w = Math.max(canvas_w - 2 * margin_px, 1);
  const room_h = Math.max(canvas_h - 2 * margin_px, 1);
  const scale = clampScale(Math.min(room_w / width, room_h / height));
  return {
    scale,
    offset_x: (canvas_w - width * scale) / 2,
    offset_y: (canvas_h - height * scale) / 2,
  };
}

export function toWorld(v: Viewport, sx: number, sy: number): { x: number; y: number } {
  return { x: (sx - v.offset_x) / v.scale, y: (sy - v.offset_y) / v.scale };
}

export function toScreen(v: Viewport, p: { x: number; y: number }): { x: number; y: number } {
  return { x: p.x * v.scale + v.offset_x, y: p.y * v.scale + v.offset_y };
}

/** Keeps the world point under (sx, sy) fixed. */
export function zoomAt(v: Viewport, sx: number, sy: number, factor: number): Viewport {
  const scale = clampScale(v.scale * factor);
  const world = toWorld(v, sx, sy);
  return { scale, offset_x: sx - world.x * scale, offset_y: sy - world.y * scale };
}

export function pan(v: Viewport, dx_px: number, dy_px: number): Viewport {
  return { ...v, offset_x: v.offset_x + dx_px, offset_y: v.offset_y + dy_px };
}

/** The spacing to draw a `chosen` grid at, in world units; null when it would only be noise. */
export function visibleGridStep(chosen: number, scale: number): number | null {
  assert(chosen > 0, "a grid step is positive");
  for (let step = chosen; step <= grid_step_units_max; step *= 2) {
    if (step * scale >= grid_gap_px_min) return step;
  }
  return null;
}

function clampScale(scale: number): number {
  return Math.min(Math.max(scale, scale_min), scale_max);
}
