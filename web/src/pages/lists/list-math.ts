import type { ListInput, ListUnit } from "../../gen/api";
import type { ArmySlots, UnitProfile } from "../../gen/data";
import type { Totals } from "../../gen/engine";
import type { Engine } from "../../engine/engine";
import { engineVersionOf } from "../../engine/rules-version";

// Soft limits, the server's own (server/src/lists/validate.zig): checked here to say so before
// saving. The engine does not know them.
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

/** Minerals of one upgrade for the Composition Option with `models` (rules 9.1.7). */
export function upgradeCost(profile: UnitProfile, models: number, id: string): number {
  const at = profile.composition.findIndex((each) => each.models === models);
  return profile.upgrades.find((each) => each.id === id)?.cost_minerals[at] ?? 0;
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

/**
 * What a pick costs, from the engine; `null` until it has loaded or if it refused.
 * `rules_version` is the Content Data's release label.
 */
export function listTotals(
  engine: Engine | null,
  draft: ListInput,
  rules_version: string,
): Totals | null {
  const version = engineVersionOf(rules_version);
  const result =
    version &&
    engine?.listTotals({
      rules_version: version,
      table_settings: draft.limits,
      units: draft.units,
      tactical_cards: draft.tactical_cards,
      creep_card: draft.creep_card,
    });
  return result && "ok" in result ? result.ok : null;
}

/**
 * What the engine says about the draft before it is saved, or `null` when it is legal (or the
 * engine is not here yet: the server decides at the save). The engine's own words.
 */
export function listAdvice(
  engine: Engine | null,
  draft: ListInput,
  rules_version: string,
): string | null {
  if (!draft.faction_card) return "Choose a Faction Card.";
  const version = engineVersionOf(rules_version);
  const result =
    version &&
    engine?.validateList({
      rules_version: version,
      table_settings: draft.limits,
      list: {
        faction_card: draft.faction_card,
        tactical_cards: draft.tactical_cards,
        creep_card: draft.creep_card,
        units: draft.units,
        mission_cards: draft.mission_cards,
        deployment_cards: draft.deployment_cards,
      },
    });
  if (!result) return null;
  if ("failure" in result) return result.failure;
  return [...new Set(result.ok.messages)].join(" ") || null;
}

/** Why the server would refuse this list, or `null`. */
export function listProblem(name: string, units: readonly ListUnit[]): string | null {
  if (name.trim() === "") return "Name the list.";
  if (new TextEncoder().encode(name).length > name_bytes_max) return "That name is too long.";
  if (units.length === 0) return "Add a Unit.";
  if (units.length > units_max) return `A list holds ${units_max} Units at most.`;
  return null;
}
