// What the screen reads of an ability: its words, and the names of what the engine offers.
import { byId } from "../../data/ids";
import type { ContentData } from "../../gen/data";
import type { AbilityId, AbilityOwner, CardRef, GameView, Unit } from "../../gen/engine";
import { RESOURCE_NAMES } from "../../ui/values";
import { unitName } from "../unit-name";

/** The ready cards the engine says may be named to lower a cost, by card index. */
export function discounters(
  content: ContentData,
  view: GameView,
  seat: number,
  indexes: readonly number[],
): { index: number; label: string }[] {
  const held = view.players[seat]?.cards ?? [];
  return indexes.flatMap((index) => {
    const card = held[index] && cardOf(content, held[index].card);
    return card ? [{ index, label: `Discount: ${card.name}` }] : [];
  });
}

/** The card's name for an option of a modal ability. */
export function optionName(
  content: ContentData,
  view: GameView,
  seat: number,
  draft: { owner: AbilityOwner; ability: AbilityId },
  option: number,
): string {
  const text = textOf(content, view, seat, draft.owner, draft.ability);
  return text?.options[option] ?? `Option ${option + 1}`;
}

export function cardOf(content: ContentData, ref: CardRef) {
  if ("faction" in ref) return byId(content.faction_cards, ref.faction);
  if ("tactical" in ref) return byId(content.tactical_cards, ref.tactical);
  if ("creep" in ref) return byId(content.creep_cards, ref.creep);
  return byId(content.virus_cards, ref.virus);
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
    return card && byId(card.abilities, ability);
  }
  const unit = byId(view.units, owner.unit);
  const profile = byId(content.units, unit?.profile);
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
  return unitName(content, view, owner.unit);
}

/** What the player's card at `index` gives when Exhausted; 0 for a Creep Card. */
export function resourceAt(
  content: ContentData,
  view: GameView,
  seat: number,
  index: number,
): number {
  const held = view.players[seat]?.cards[index];
  const card = held === undefined ? undefined : cardOf(content, held.card);
  return card !== undefined && "resource" in card ? card.resource : 0;
}

export function ownDeployed(units: readonly Unit[], seat: number): Unit[] {
  return units.filter((unit) => unit.owner === seat && unit.models.length > 0);
}

/** The resource the player's cards give, e.g. "CP", from their Faction Card; "" without one. */
export function resourceNameOf(content: ContentData, view: GameView, seat: number): string {
  const cards = (view.players[seat]?.cards ?? []).map((each) => cardOf(content, each.card));
  const faction = cards.find((card) => card && "faction" in card);
  return faction && "faction" in faction ? RESOURCE_NAMES[faction.faction] : "";
}
