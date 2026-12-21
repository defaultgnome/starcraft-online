// Which cards a step shows. Pure, so it tests in node. Legality is the engine's answer.
import type { ArmySlot, Faction, FactionCard, FactionCardId, UnitProfile } from "../../gen/data";

/** Whether a card locked to a Faction Card, if it is, may go with the chosen one. */
export function unlocked(
  card: { faction_card_required: FactionCardId | null },
  faction_card: FactionCardId | null,
): boolean {
  return card.faction_card_required === null || card.faction_card_required === faction_card;
}

/** The faction's cards, less those locked to a Faction Card that is not the chosen one. */
export function offered<
  Card extends { faction: Faction; faction_card_required: FactionCardId | null },
>(cards: readonly Card[], faction: Faction, faction_card: FactionCardId | null): Card[] {
  return cards.filter((card) => card.faction === faction && unlocked(card, faction_card));
}

/**
 * ASHES OF THE UED: the Faction Card lets in Terran Units that are both Ground and Mechanical.
 * The engine's `infestedTerran`, asked in the browser to decide which cards a step shows.
 */
export function infestedTerran(
  profile: UnitProfile,
  faction_card: FactionCard | undefined,
): boolean {
  if (!faction_card?.abilities.some((ability) => ability.id === "ashes_of_the_ued")) return false;
  const tags = profile.combat_tags;
  return profile.faction === "terran" && tags.includes("ground") && tags.includes("mechanical");
}

export function matches(name: string, search: string): boolean {
  return name.toLowerCase().includes(search.trim().toLowerCase());
}

const slot_order: readonly ArmySlot[] = ["hero", "core", "elite", "support"];

export function unitGroups(
  profiles: readonly UnitProfile[],
): { slot: ArmySlot; profiles: UnitProfile[] }[] {
  return slot_order
    .map((slot) => ({ slot, profiles: profiles.filter((profile) => profile.slot === slot) }))
    .filter((group) => group.profiles.length > 0);
}
