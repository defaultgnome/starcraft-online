// What a list is limited by, and the Draft cards that go with it (rules 9.2). Pure, so it tests
// in node. Whether the cards are legal is the server's answer; this only offers and trims.
import type { CustomLimits, EngagementScale, Limits } from "../../gen/api";
import { SCALE_NAMES } from "../../ui/values";

/** Rules 9.2: each list brings 2 Mission and 2 Deployment Cards. */
export const draft_cards_per_kind = 2;

/** R-010, the engine's `data.engagement_scale.gas_percent`: the gas a Custom list starts with. */
const custom_gas_percent = 10;

/** Gas follows the typed Minerals until the player sets it to something else. */
export function withMinerals(limits: CustomLimits, minerals_max: number): CustomLimits {
  const share = (minerals: number) => Math.floor((minerals * custom_gas_percent) / 100);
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
 * The cards the list may be given: those of its scale, and all of them under Custom limits
 * (no rule attaches to a Custom list's cards; see issue #43).
 */
export function pickable<Id, Card extends Printed<Id>>(
  cards: readonly Card[],
  limits: Limits,
): Card[] {
  if ("custom" in limits) return [...cards];
  return cards.filter((card) => card.engagement_scale === limits.scale);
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

/** Choose a card, or take it back; a third card is not taken. */
export function toggleCard<Id>(chosen: readonly Id[], id: Id): Id[] {
  if (chosen.includes(id)) return chosen.filter((each) => each !== id);
  return chosen.length < draft_cards_per_kind ? [...chosen, id] : [...chosen];
}
