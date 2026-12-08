import type { CustomLimits, Limits } from "../gen/api";
import type { Engine } from "./engine";

/**
 * Where choosing Custom starts: the limits the table or list has now, which the engine says
 * for a scale. `null` until the engine has loaded, so nothing is guessed.
 */
export function customStart(limits: Limits, engine: Engine | null): CustomLimits | null {
  if ("custom" in limits) return limits.custom;
  const result = engine?.tableLimits(limits);
  return result && "ok" in result ? result.ok : null;
}
