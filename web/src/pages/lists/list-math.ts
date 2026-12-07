import type { ListUnit } from "../../gen/api";
import type { UnitProfile } from "../../gen/data";

// Soft limits, the server's own (lists/validate.zig): checked here to say so before saving.
export const name_bytes_max = 40;
export const units_max = 30;

export function clampModels(profile: UnitProfile, models: number): number {
  return Math.min(profile.models_max, Math.max(profile.models_min, models));
}

/** Current Supply of a Unit: the highest bracket its model count reaches. */
export function supplyFor(profile: UnitProfile, models: number): number {
  return profile.supply.reduce(
    (supply, bracket) => (models >= bracket.models_min ? bracket.supply : supply),
    0,
  );
}

export function totals(units: readonly ListUnit[], profiles: readonly UnitProfile[]) {
  let minerals = 0;
  let supply = 0;
  for (const unit of units) {
    const profile = profiles.find((candidate) => candidate.id === unit.profile);
    if (!profile) continue;
    minerals += profile.cost_minerals;
    supply += supplyFor(profile, unit.models);
  }
  return { minerals, supply };
}

/** Why the server would refuse this list, or `null`. */
export function listProblem(name: string, units: readonly ListUnit[]): string | null {
  if (name.trim() === "") return "Name the list.";
  if (new TextEncoder().encode(name).length > name_bytes_max) return "That name is too long.";
  if (units.length === 0) return "Add a Unit.";
  if (units.length > units_max) return `A list holds ${units_max} Units at most.`;
  return null;
}
