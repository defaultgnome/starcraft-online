// What the side panels show, derived from the Game View and the Content Data.
import type { ListInput } from "../gen/api";
import type { AbilityText, ContentData, FactionCard, TacticalCard, UnitProfile } from "../gen/data";
import type { GameView, Phase, Trigger, Unit } from "../gen/engine";
import { RESOURCE_NAMES } from "../ui/values";

/** What the match bar knows about a player that the Game View does not carry. */
export interface PlayerInfo {
  name: string;
  list: string;
  vp: number | null;
  timer_ms: number | null;
  cards: SideCards;
}

/** The cards of a player's List: what the Cards view shows. */
export type SideCards = Pick<ListInput, "faction_card" | "tactical_cards" | "creep_card">;

export interface CardModel {
  id: string;
  name: string;
  /** The resource the card gives when Exhausted, e.g. "2 CP". */
  worth: string | null;
  abilities: string[];
  status: "ready" | "active" | "spent";
}

export interface UnitModel {
  id: number;
  name: string;
  models_alive: number;
  models_max: number;
  supply: number;
  upgrades: string[];
  state: "normal" | "active" | "off";
}

export interface SideModel {
  active: boolean;
  fielded_supply: number;
  available_supply: number | null;
  cards: CardModel[];
  groups: { deployed: UnitModel[]; reserved: UnitModel[]; destroyed: UnitModel[] };
}

export const phase_labels: Record<Phase, string> = {
  movement: "Movement phase",
  assault: "Assault phase",
  combat: "Combat phase",
  scoring: "Scoring phase",
};

/** Both sides, in seat order. */
export function sidesOf(
  view: GameView,
  content: ContentData,
  supply_max: number | null,
  cards: [SideCards, SideCards],
): [SideModel, SideModel] {
  const side = (seat: 0 | 1) => ({
    ...sideOf(view, content, seat, supply_max),
    cards: cardModels(content, cards[seat]),
  });
  return [side(0), side(1)];
}

/** The Current Supply Value of a Unit with `models_alive` Models left. */
export function supplyOf(profile: UnitProfile, models_alive: number): number {
  let supply = 0;
  for (const bracket of profile.supply) {
    if (models_alive >= bracket.models_min) supply = bracket.supply;
  }
  return supply;
}

export function formatClock(ms: number | null): string {
  if (ms === null) return "—";
  const seconds = Math.floor(Math.max(ms, 0) / 1000);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
}

function sideOf(
  view: GameView,
  content: ContentData,
  player: number,
  supply_max: number | null,
): Omit<SideModel, "cards"> {
  const decision = view.decisions.at(-1);
  const body = decision && Object.values(decision)[0];
  const trigger =
    decision && "reaction_window" in decision
      ? triggerUnit(decision.reaction_window.trigger)
      : null;
  const groups: SideModel["groups"] = { deployed: [], reserved: [], destroyed: [] };
  let fielded_supply = 0;
  for (const unit of view.units) {
    if (unit.owner !== player) continue;
    const profile = profileOf(content, unit);
    const model = unitModel(unit, profile, unit.id === trigger);
    if (!unit.deployed) groups.reserved.push(model);
    else if (model.models_alive === 0) groups.destroyed.push(model);
    else {
      groups.deployed.push(model);
      fielded_supply += model.supply;
    }
  }
  return {
    active: body?.player === player,
    fielded_supply,
    available_supply: supply_max === null ? null : Math.max(supply_max - fielded_supply, 0),
    groups,
  };
}

// The Unit a Trigger is about; a Round or Phase Trigger names none.
function triggerUnit(trigger: Trigger): number | null {
  const what = Object.values(trigger)[0];
  return what && "unit" in what ? what.unit : null;
}

function profileOf(content: ContentData, unit: Unit): UnitProfile {
  const profile = content.units.find((candidate) => candidate.id === unit.profile);
  if (!profile) throw new Error(`No unit data for ${unit.profile}.`);
  return profile;
}

// A Unit in Reserves lists no Models: it shows at full strength. A deployed Unit with none is
// destroyed (the engine does not yet apply Model removal). The view carries neither the List's
// size nor its upgrades: full strength is the profile's largest Composition Option.
function unitModel(unit: Unit, profile: UnitProfile, triggered: boolean): UnitModel {
  const in_reserves = !unit.deployed && unit.models.length === 0;
  const alive = in_reserves ? largest(profile).models : unit.models.length;
  return {
    id: unit.id,
    name: profile.name,
    models_alive: alive,
    models_max: largest(profile).models,
    supply: supplyOf(profile, alive),
    upgrades: [],
    state: alive === 0 ? "off" : triggered ? "active" : "normal",
  };
}

// Every card reads "ready": the Game View does not expose which are Exhausted.
function cardModels(content: ContentData, cards: SideCards): CardModel[] {
  const faction = content.faction_cards.filter((card) => card.id === cards.faction_card);
  const tactical = cards.tactical_cards.flatMap((id) =>
    content.tactical_cards.filter((card) => card.id === id),
  );
  const creep = content.creep_cards.filter((card) => card.id === cards.creep_card);
  return [
    ...[...faction, ...tactical].map(resourceCardModel),
    ...creep.map((card) => cardModel(card, null)),
  ];
}

function cardModel(
  card: { id: string; name: string; abilities: AbilityText[] },
  worth: string | null,
): CardModel {
  return {
    id: card.id,
    name: card.name,
    worth,
    abilities: card.abilities.map((ability) => ability.name),
    status: "ready",
  };
}

function resourceCardModel(card: FactionCard | TacticalCard): CardModel {
  return cardModel(card, `${card.resource} ${RESOURCE_NAMES[card.faction]}`);
}

/** Every Faction, Tactical and Creep Card of the Content Data, for the `/dev/cards` preview. */
export function allCardModels(content: ContentData): CardModel[] {
  return [
    ...content.faction_cards.map(resourceCardModel),
    ...content.tactical_cards.map(resourceCardModel),
    ...content.creep_cards.map((card) => cardModel(card, null)),
  ];
}

/** Every Unit profile at full strength, as the in-game Unit row shows it. */
export function allUnitModels(content: ContentData): UnitModel[] {
  return content.units.map((profile, index) =>
    unitModel(
      { id: index, owner: 0, profile: profile.id, deployed: false, models: [] } as unknown as Unit,
      profile,
      false,
    ),
  );
}

// ponytail: the view does not carry the List's Composition Option, so the largest stands in.
function largest(profile: UnitProfile) {
  const option = profile.composition.at(-1);
  if (!option) throw new Error(`${profile.name} has no Composition Option.`);
  return option;
}
