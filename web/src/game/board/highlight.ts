// What the board marks about a Unit besides its selection: spent, able to act, hovered.
import type { SettingsEffects, SettingsHoverData } from "../../gen/api";
import type { GameView, Unit } from "../../gen/engine";

/** The Unit already took its activation in this phase. */
export function isSpent(unit: Pick<Unit, "activated_in">, view: Pick<GameView, "phase">): boolean {
  return unit.activated_in !== null && unit.activated_in === view.phase;
}

/** The tooltip lines: name, Models alive / at start, and (in full) whether it activated. */
export function tooltipOf(
  unit: Unit,
  name: string,
  view: Pick<GameView, "phase">,
  data: SettingsHoverData,
): string[] {
  // ponytail: a Unit without a starting count reads as at full strength
  const max = Math.max(unit.model_count_starting || 0, unit.models.length);
  const lines = [name, `Models ${unit.models.length}/${max}`];
  if (data === "full") lines.push(isSpent(unit, view) ? "Activated" : "Not activated");
  return lines;
}

/** Units that may be chosen pulse; with effects off or reduced motion they stay lit. */
export function glowOf(effects: SettingsEffects, reduced_motion: boolean): "pulse" | "still" {
  return effects === "off" || reduced_motion ? "still" : "pulse";
}
