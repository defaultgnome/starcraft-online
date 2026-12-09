import type { ArmyList, ListInput } from "../../gen/api";
import type { ArmySlot, ArmySlots, UnitProfile } from "../../gen/data";
import type { ListCheck, ListReport, Totals } from "../../gen/engine";
import type { Engine } from "../../engine/engine";
import { engineVersionOf } from "../../engine/rules-version";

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
  const result = engine?.listTotals({
    rules_version: engineVersionOf(rules_version),
    table_settings: draft.limits,
    units: draft.units,
    tactical_cards: draft.tactical_cards,
    creep_card: draft.creep_card,
  });
  return result && "ok" in result ? result.ok : null;
}

/**
 * The engine's legality report of the draft, with its own words for a failure. Both are null
 * without a Faction Card (the engine needs one) and until the engine has loaded.
 */
export function listCheck(
  engine: Engine | null,
  draft: ListInput,
  rules_version: string,
): { check: ListCheck | null; failure: string | null } {
  const faction_card = draft.faction_card;
  const result =
    faction_card &&
    engine?.validateList({
      rules_version: engineVersionOf(rules_version),
      table_settings: draft.limits,
      list: {
        faction_card,
        tactical_cards: draft.tactical_cards,
        creep_card: draft.creep_card,
        units: draft.units,
        mission_cards: draft.mission_cards,
        deployment_cards: draft.deployment_cards,
      },
    });
  if (!result) return { check: null, failure: null };
  if ("failure" in result) return { check: null, failure: result.failure };
  return { check: result.ok, failure: null };
}

/** A stored list as the editor and the engine take it. */
export function inputOf(list: ArmyList): ListInput {
  const { id: _id, minerals: _m, playable: _p, updated_at_s: _u, ...input } = list;
  return input;
}

/** Each Army Slot the list has open or uses, as "used/open" (rules 9.1.4). */
export function slotCounts(
  report: Pick<ListReport, "slots_used" | "slots_open">,
): { slot: ArmySlot; used: number; open: number }[] {
  const slots = Object.keys(report.slots_open) as ArmySlot[];
  return slots
    .map((slot) => ({ slot, used: report.slots_used[slot], open: report.slots_open[slot] }))
    .filter(({ used, open }) => used > 0 || open > 0);
}
