// A moved Model slides from where the last view had it: how a result animates (H1).
import { byId } from "../../data/ids";
import type { Settings } from "../../gen/api";
import type { Event, GameView, Model, Point } from "../../gen/engine";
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

/**
 * `from` with each Unit's Models at the indices they have in `view`, so a glide pairs a Model with
 * itself: a casualty or a returned Model shifts the ones after it.
 */
export function pairedModels(from: GameView, view: GameView, events: readonly Event[]): GameView {
  const models = new Map<number, Model[]>(from.units.map((unit) => [unit.id, [...unit.models]]));
  for (const event of events) {
    if ("model_removed" in event) {
      // Each index counts the removals before it.
      models.get(event.model_removed.unit)?.splice(event.model_removed.model, 1);
    } else if ("model_returned" in event) {
      const { unit, model } = event.model_returned;
      // The event has no index: the new view says where the engine put it.
      const at = byId(view.units, unit)?.models.findIndex(
        ({ position }) => position.x === model.position.x && position.y === model.position.y,
      );
      if (at !== undefined && at >= 0) models.get(unit)?.splice(at, 0, model);
    }
  }
  const units = from.units.map((unit) => ({ ...unit, models: models.get(unit.id) ?? [] }));
  return { ...from, units };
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
