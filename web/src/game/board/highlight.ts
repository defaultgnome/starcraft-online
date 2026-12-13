// What the board marks about a Unit besides its selection: spent, able to act, hovered.
import type { SettingsEffects, SettingsHoverData } from "../../gen/api";
import type { GameView, Unit } from "../../gen/engine";
import type { UnitModel } from "../view-model";
import type { HoveredTerrain } from "./battlefield";

/** The Unit already took its activation in this phase. */
export function isSpent(unit: Pick<Unit, "activated_in">, view: Pick<GameView, "phase">): boolean {
  return unit.activated_in !== null && unit.activated_in === view.phase;
}

/** The tooltip lines, from the same Unit model as the row: name, Models, and (in full) state. */
export function tooltipOf(
  unit: Pick<UnitModel, "name" | "models_alive" | "models_max" | "activated">,
  data: SettingsHoverData,
): string[] {
  const lines = [unit.name, `Models ${unit.models_alive}/${unit.models_max}`];
  if (data === "full") lines.push(unit.activated ? "Activated" : "Not activated");
  return lines;
}

export function terrainTooltipOf({ kind, size, effective_size }: HoveredTerrain): string[] {
  const lines = [`${kind.charAt(0).toUpperCase()}${kind.slice(1)}`, `Size ${size}`];
  if (effective_size !== size) lines.push(`Effective Size ${effective_size}`);
  return lines;
}

/** Units that may be chosen pulse; with effects off or subtle, or reduced motion, they stay lit. */
export function glowOf(effects: SettingsEffects, reduced_motion: boolean): "pulse" | "still" {
  return effects !== "full" || reduced_motion ? "still" : "pulse";
}
