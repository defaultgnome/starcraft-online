// What the screen reads of an ability: its words, what may pay for it, and its options.
import type { ContentData } from "../../gen/data";
import type { AbilityId, AbilityOwner, CardRef, GameView, Trigger, Unit } from "../../gen/engine";
import { profileName } from "../unit-name";

/**
 * The modal abilities' options in card order, mirroring the engine's `option_count`; every other
 * ability is option 0. The view does not name the options, so the names live here.
 */
const option_names: Partial<Record<AbilityId, readonly string[]>> = {
  orders: ["Critical Hit (2)", "Ignore Disengage", "Remove Activation Marker"],
  broodmother: ["Size 1: +1 IMPACT", "Size 2: Critical Hit (1)", "Size 3+: Tough (1)"],
};

/** The card abilities named with a use to lower its cost; no query says which these are. */
const discounting: ReadonlySet<AbilityId> = new Set(["ancestral_wisdom", "advanced_training"]);

/** The ready cards whose ability may be named to lower a cost; the engine judges which does. */
export function discounters(
  content: ContentData,
  view: GameView,
  seat: number,
  owner: AbilityOwner,
): { index: number; label: string }[] {
  const used = "card" in owner ? owner.card : null;
  return (view.players[seat]?.cards ?? []).flatMap((held, index) => {
    const card = cardOf(content, held.card);
    const text = card?.abilities.find((ability) => discounting.has(ability.id));
    if (held.exhausted || index === used || !card || !text) return [];
    return [{ index, label: `Discount: ${text.name} (${card.name})` }];
  });
}

export function optionCount(ability: AbilityId): number {
  return option_names[ability]?.length ?? 0;
}

/** The card's name for an option of a modal ability. */
export function optionName(ability: AbilityId, option: number): string {
  return option_names[ability]?.[option] ?? `Option ${option + 1}`;
}

export function cardOf(content: ContentData, ref: CardRef) {
  if ("faction" in ref) return content.faction_cards.find((card) => card.id === ref.faction);
  if ("tactical" in ref) return content.tactical_cards.find((card) => card.id === ref.tactical);
  return content.creep_cards.find((card) => card.id === ref.creep);
}

/** The printed ability: of the Unit's profile and upgrades, or of the player's card. */
export function textOf(
  content: ContentData,
  view: GameView,
  seat: number,
  owner: AbilityOwner,
  ability: AbilityId,
) {
  if ("card" in owner) {
    const held = view.players[seat]?.cards[owner.card];
    const card = held === undefined ? undefined : cardOf(content, held.card);
    return card?.abilities.find((text) => text.id === ability);
  }
  const unit = view.units.find((other) => other.id === owner.unit);
  const profile = content.units.find((other) => other.id === unit?.profile);
  const upgrades = profile?.upgrades.map((upgrade) => upgrade.ability) ?? [];
  return [...(profile?.abilities ?? []), ...upgrades].find((text) => text?.id === ability);
}

export function ownerName(
  content: ContentData,
  view: GameView,
  seat: number,
  owner: AbilityOwner,
): string {
  if ("card" in owner) {
    const held = view.players[seat]?.cards[owner.card];
    return (held && cardOf(content, held.card)?.name) ?? "a card";
  }
  const profile = view.units.find((other) => other.id === owner.unit)?.profile;
  return profile === undefined ? "a Unit" : profileName(content, profile);
}

/** The ready cards that can pay: they give a Resource, and are not the card being used. */
export function payers(
  content: ContentData,
  view: GameView,
  seat: number,
  owner: AbilityOwner,
): { index: number; label: string }[] {
  const used = "card" in owner ? owner.card : null;
  return (view.players[seat]?.cards ?? []).flatMap((held, index) => {
    const card = cardOf(content, held.card);
    const resource = card !== undefined && "resource" in card ? card.resource : 0;
    if (held.exhausted || index === used || card === undefined || resource === 0) return [];
    return [{ index, label: `Pay ${card.name} (${resource})` }];
  });
}

/** The Units a Reaction Window's trigger names. */
export function namedBy(trigger: Trigger): number[] {
  const body = Object.values(trigger)[0] as Record<string, unknown> | undefined;
  const fields = ["unit", "attacker", "from_unit", "target", "targets"];
  return fields.flatMap((field) => [body?.[field]].flat()).filter((id) => typeof id === "number");
}

export function ownDeployed(units: readonly Unit[], seat: number): Unit[] {
  return units.filter((unit) => unit.owner === seat && unit.models.length > 0);
}
