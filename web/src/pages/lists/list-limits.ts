// What a list is limited by, and the Draft cards that go with it (rules 9.2). Pure, so it tests
// in node. Whether the cards are legal is the server's answer; this only offers and trims.
import type { CustomLimits, EngagementScale, Limits } from "../../gen/api";
import { draft_cards_per_kind, gas_percent } from "../../gen/limits";
import { SCALE_NAMES } from "../../ui/values";

/** Rules 9.2: each list brings 2 Mission and 2 Deployment Cards. */
export { draft_cards_per_kind };

/** Gas follows the typed Minerals (R-010: a share of them) until the player sets it apart. */
export function withMinerals(limits: CustomLimits, minerals_max: number): CustomLimits {
  const share = (minerals: number) => Math.floor((minerals * gas_percent) / 100);
  const follows = limits.gas_max === share(limits.minerals_max);
  return { minerals_max, gas_max: follows ? share(minerals_max) : limits.gas_max };
}

/** A list is built for a scale or for Custom limits; Custom is not a scale. */
export type ScaleChoice = EngagementScale | "custom";

export const scale_choice_names: Record<ScaleChoice, string> = {
  ...SCALE_NAMES,
  custom: "Custom",
};

export function scaleChoice(limits: Limits): ScaleChoice {
  return "custom" in limits ? "custom" : limits.scale;
}

/**
 * Custom starts from `custom_start`, the engine's answer for the limits the list has now; with
 * none yet, the limits stay.
 */
export function limitsForChoice(
  choice: ScaleChoice,
  current: Limits,
  custom_start: CustomLimits | null,
): Limits {
  if (choice !== "custom") return { scale: choice };
  return custom_start ? { custom: custom_start } : current;
}

interface Printed<Id> {
  id: Id;
  engagement_scale: EngagementScale;
}

/**
 * The cards the list may be given: those of its scale. Under Custom limits the cards must share
 * one scale (R-011), so once one is chosen (`chosen`, of either kind) only that scale's remain.
 */
export function pickable<Id, Card extends Printed<Id>>(
  cards: readonly Card[],
  limits: Limits,
  chosen: EngagementScale | null = null,
): Card[] {
  if ("custom" in limits) {
    return cards.filter((card) => !chosen || card.engagement_scale === chosen);
  }
  return cards.filter((card) => card.engagement_scale === limits.scale);
}

/** The scale of the first of `ids` (list order) found in `cards`; none chosen: `null`. */
export function chosenScale<Id>(
  cards: readonly Printed<Id>[],
  ids: readonly Id[],
): EngagementScale | null {
  const first = ids.map((id) => cards.find((card) => card.id === id)).find(Boolean);
  return first?.engagement_scale ?? null;
}

/** The chosen cards that stay valid when the list's limits change. */
export function keptCards<Id>(
  chosen: readonly Id[],
  cards: readonly Printed<Id>[],
  limits: Limits,
): Id[] {
  const allowed = pickable(cards, limits).map((card) => card.id);
  return chosen.filter((id) => allowed.includes(id));
}

/** The cards to show: those pickable, and any chosen ones, so a wrong-scale pick can go back. */
export function shown<Id, Card extends Printed<Id>>(
  cards: readonly Card[],
  limits: Limits,
  scale: EngagementScale | null,
  chosen: readonly Id[],
): Card[] {
  const allowed = pickable(cards, limits, scale);
  return cards.filter((card) => allowed.includes(card) || chosen.includes(card.id));
}

/** Kept cards after a limits change; Custom cards also agree on one scale (R-011). */
export function repairedCards<M, D>(
  missions: readonly M[],
  mission_catalog: readonly Printed<M>[],
  deployments: readonly D[],
  deployment_catalog: readonly Printed<D>[],
  limits: Limits,
): { mission_cards: M[]; deployment_cards: D[] } {
  const missions_kept = keptCards(missions, mission_catalog, limits);
  const deployments_kept = keptCards(deployments, deployment_catalog, limits);
  if (!("custom" in limits)) {
    return { mission_cards: missions_kept, deployment_cards: deployments_kept };
  }
  const scale =
    chosenScale(mission_catalog, missions_kept) ??
    chosenScale(deployment_catalog, deployments_kept);
  const same = <Id>(catalog: readonly Printed<Id>[], ids: Id[]) =>
    ids.filter((id) => catalog.find((c) => c.id === id)?.engagement_scale === scale);
  return {
    mission_cards: same(mission_catalog, missions_kept),
    deployment_cards: same(deployment_catalog, deployments_kept),
  };
}

/** Choose a card, or take it back; a third card is not taken. */
export function toggleCard<Id>(chosen: readonly Id[], id: Id): Id[] {
  if (chosen.includes(id)) return chosen.filter((each) => each !== id);
  return chosen.length < draft_cards_per_kind ? [...chosen, id] : [...chosen];
}
