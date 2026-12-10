// A moved Model slides from where the last view had it: how a result animates (H1).
import { byId } from "../../data/ids";
import type { Settings } from "../../gen/api";
import type { GameView, Point } from "../../gen/engine";
import { atGameSpeed } from "../game-speed";

/** A glide at 100% game speed. Soft. */
const glide_ms_normal = 300;

export interface Glide {
  from: GameView;
  started_ms: number;
  duration_ms: number;
}

export function glideMs(settings: Settings): number {
  if (settings.reduced_motion) return 0;
  return atGameSpeed(glide_ms_normal, settings.video.game_speed_percent);
}

export function glideRunning(glide: Glide | null, now_ms: number): boolean {
  return glide !== null && now_ms - glide.started_ms < glide.duration_ms;
}

/** Where to draw the Model that now stands at `to`. */
export function glidedPosition(
  glide: Glide | null,
  unit: number,
  model: number,
  to: Point,
  now_ms: number,
): Point {
  if (glide === null || !glideRunning(glide, now_ms)) return to;
  const before = byId(glide.from.units, unit);
  const from = before?.deployed ? before.models[model]?.position : undefined;
  if (from === undefined) return to;
  const part = Math.max(now_ms - glide.started_ms, 0) / glide.duration_ms;
  return { x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part };
}
