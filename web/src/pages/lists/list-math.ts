import type { ListInput, ListUnit } from "../../gen/api";
import type { ArmySlots, ContentData, UnitProfile } from "../../gen/data";

// Soft limits, the server's own (lists/validate.zig): checked here to say so before saving.
export const name_bytes_max = 40;
export const units_max = 30;
export const tactical_cards_max = 20;

/** The Composition Option `by` options away from the one with `models` (rules 9.1.6), held to
 * the card's options. A count the card lacks steps from its first option. */
export function stepModels(profile: UnitProfile, models: number, by: number): number {
  const options = profile.composition;
  const at = Math.max(
    0,
    options.findIndex((each) => each.models === models),
  );
  return option(profile, Math.min(options.length - 1, Math.max(0, at + by))).models;
}

/** The card's Composition Option at `index`; negative counts from the end. */
export function option(profile: UnitProfile, index: number) {
  const found = profile.composition.at(index);
  if (!found) throw new Error(`${profile.name} has no Composition Option ${index}.`);
  return found;
}

/** Minerals of the card's Composition Option with `models`, 0 when the card has none. */
export function costFor(profile: UnitProfile, models: number): number {
  return profile.composition.find((each) => each.models === models)?.cost_minerals ?? 0;
}

/** Minerals of one upgrade for the Composition Option with `models` (rules 9.1.7). */
export function upgradeCost(profile: UnitProfile, models: number, id: string): number {
  const at = profile.composition.findIndex((each) => each.models === models);
  return profile.upgrades.find((each) => each.id === id)?.cost_minerals[at] ?? 0;
}

/** Minerals of a Unit: its Composition Option and its upgrades. */
export function unitCost(profile: UnitProfile, unit: ListUnit): number {
  return unit.upgrades.reduce(
    (sum, id) => sum + upgradeCost(profile, unit.models, id),
    costFor(profile, unit.models),
  );
}

/** Vespene Gas the list's Tactical and Creep Cards cost. */
export function gasFor(
  list: Pick<ListInput, "tactical_cards" | "creep_card">,
  content: ContentData,
): number {
  const creep = content.creep_cards.find((card) => card.id === list.creep_card);
  return list.tactical_cards.reduce(
    (sum, id) => sum + (content.tactical_cards.find((card) => card.id === id)?.cost_gas ?? 0),
    creep?.cost_gas ?? 0,
  );
}

export function slotsLine(slots: ArmySlots): string {
  return Object.entries(slots)
    .filter(([, count]) => count > 0)
    .map(([slot, count]) => `${count} ${slot}`)
    .join(" · ");
}

export function toggled<T>(items: readonly T[], item: T): T[] {
  return items.includes(item) ? items.filter((each) => each !== item) : [...items, item];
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
    minerals += unitCost(profile, unit);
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
