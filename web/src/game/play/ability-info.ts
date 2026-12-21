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
  return byId(content.creep_cards, ref.creep);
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

/** The cards the engine says may pay, by card index, with what each gives. */
export function payers(
  content: ContentData,
  view: GameView,
  seat: number,
  indexes: readonly number[],
): { index: number; label: string }[] {
  const held = view.players[seat]?.cards ?? [];
  return indexes.flatMap((index) => {
    const card = held[index] && cardOf(content, held[index].card);
    const resource = card !== undefined && "resource" in card ? card.resource : 0;
    return card ? [{ index, label: `Pay ${card.name} (${resource})` }] : [];
  });
}

export function ownDeployed(units: readonly Unit[], seat: number): Unit[] {
  return units.filter((unit) => unit.owner === seat && unit.models.length > 0);
}

/**
 * What the player still owes for the ability aimed, e.g. "2 CP": its printed cost less the
 * cards and discounts named (each takes off 1, as the engine prices it). An "X" cost is owed
 * until a card or discount is named. Null when it costs nothing or is paid. The engine's passive
 * reductions are not known here.
 */
export function dueOf(
  content: ContentData,
  view: GameView,
  seat: number,
  draft: {
    owner: AbilityOwner;
    ability: AbilityId;
    payment: readonly number[];
    discounts?: readonly unknown[];
  },
): string | null {
  const cost = textOf(content, view, seat, draft.owner, draft.ability)?.cost;
  if (!cost) return null;
  const held = view.players[seat]?.cards ?? [];
  const cards = held.map((each) => cardOf(content, each.card));
  const faction = cards.find((card) => card && "faction" in card);
  const resource = faction && "faction" in faction ? RESOURCE_NAMES[faction.faction] : "";
  const paid = draft.payment.reduce((sum, at) => {
    const card = cards[at];
    return sum + (card && "resource" in card ? card.resource : 0);
  }, 0);
  const off = draft.discounts?.length ?? 0;
  if ("variable" in cost) return paid > 0 || off > 0 ? null : `X ${resource}`.trim();
  const owed = cost.amount - paid - off;
  return owed > 0 ? `${owed} ${resource}`.trim() : null;
}
