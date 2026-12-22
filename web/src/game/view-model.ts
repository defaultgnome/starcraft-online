// What the side panels show, derived from the Game View and the Content Data.
import { isSpent } from "./board/highlight";
import { byId } from "../data/ids";
import type { ListInput } from "../gen/api";
import type {
  AbilityText,
  ContentData,
  MissionCard,
  Faction,
  FactionCard,
  TacticalCard,
  UnitProfile,
  Upgrade,
} from "../gen/data";
import type { Engine } from "../engine/engine";
import { engineVersionOf } from "../engine/rules-version";
import type { GameView, Phase, SupplyReport, Unit, CardState } from "../gen/engine";
import { RESOURCE_NAMES } from "../ui/values";
import { nameWithStatus } from "./unit-name";

/** What the match bar knows about a player that the Game View does not carry. */
export interface PlayerInfo {
  name: string;
  list: string;
  vp: number | null;
  timer_ms: number | null;
  cards: SideCards;
}

/** The cards of a player's List: what the Cards view shows. */
export type SideCards = Pick<
  ListInput,
  "faction_card" | "tactical_cards" | "creep_card" | "virus_card"
>;

export interface CardModel {
  id: string;
  /** Its place in the player's cards of the Game View, as a payment names it; null off them. */
  index: number | null;
  name: string;
  /** The resource the card gives when Exhausted, e.g. "2 CP". */
  worth: string | null;
  /** The number of `worth`, shown before the name. */
  value: number | null;
  abilities: { name: string; text: string }[];
  status: "ready" | "active" | "spent";
}

export interface UnitModel {
  id: number;
  name: string;
  faction: Faction;
  models_alive: number;
  models_max: number;
  /** The Current Supply Value, from the engine; null until it has answered. */
  supply: number | null;
  /** The Upgrades the Unit carries. */
  upgrades: Upgrade[];
  damage: number;
  /** The whole profile, for the info popover's Unit sheet. */
  profile: UnitProfile;
  state: "normal" | "active" | "off";
  /** Took its activation this phase. */
  activated: boolean;
}

export interface SideModel {
  active: boolean;
  /** What the Units on the battlefield take from the Pool; null until the engine has answered. */
  fielded_supply: number | null;
  /** What is left of the Pool, never below 0; null when unlimited or not yet known. */
  available_supply: number | null;
  cards: CardModel[];
  groups: { deployed: UnitModel[]; reserved: UnitModel[]; destroyed: UnitModel[] };
  /** This side's Units in Reserves the view leaves out under Closed Lists. */
  reserves_hidden: number;
}

export const phase_labels: Record<Phase, string> = {
  movement: "Movement phase",
  assault: "Assault phase",
  combat: "Combat phase",
  scoring: "Scoring phase",
};

/**
 * Both sides, in seat order. `supply` is the engine's report on `view` (R-086 and Units in
 * Reserves are its business); null until it has answered. `named` are the Units marked active:
 * those the open Reaction Window's Trigger names (`reactionNamed`).
 */
export function sidesOf(
  view: GameView,
  content: ContentData,
  supply: SupplyReport | null,
  cards: [SideCards, SideCards],
  named: readonly number[],
): [SideModel, SideModel] {
  const side = (seat: 0 | 1) => ({
    ...sideOf(view, content, seat, supply, named),
    cards: cardModels(content, cards[seat], view.players?.[seat]?.cards ?? []),
  });
  return [side(0), side(1)];
}

/** The seats as the screen lays them out: your own on the right; a spectator keeps seat order. */
export function seatsLeftToRight(you: number | null | undefined): [0 | 1, 0 | 1] {
  return you === null || you === 1 ? [0, 1] : [1, 0];
}

/** Both players of a live game, in seat order. `names` come from the game, the rest is live. */
export function playersOf(
  view: GameView,
  content: ContentData,
  names: [string, string],
  clocks_ms: () => [number | null, number | null],
): [PlayerInfo, PlayerInfo] {
  const player = (seat: 0 | 1): PlayerInfo => {
    const shown = view.players[seat];
    const refs = shown?.cards.map((state) => state.card) ?? [];
    const faction = byId(content.faction_cards, shown?.faction_card);
    return {
      name: names[seat],
      // Gap: the game does not carry the List's name; its Faction Card stands in.
      list: faction?.name ?? "",
      vp: shown?.victory_points ?? null,
      // A getter, so that a ticking clock redraws only what shows it.
      get timer_ms() {
        return clocks_ms()[seat];
      },
      cards: {
        faction_card: shown?.faction_card ?? null,
        tactical_cards: refs.flatMap((ref) => ("tactical" in ref ? [ref.tactical] : [])),
        creep_card: refs.flatMap((ref) => ("creep" in ref ? [ref.creep] : []))[0] ?? null,
        virus_card: refs.flatMap((ref) => ("virus" in ref ? [ref.virus] : []))[0] ?? null,
      },
    };
  };
  return [player(0), player(1)];
}

/**
 * The Units the Trigger of the Reaction Window on top names, by the engine (`Trigger.named`);
 * none without one, or until the engine has loaded.
 */
export function reactionNamed(engine: Engine | null, view: GameView): number[] {
  const decision = view.decisions.at(-1);
  if (!decision || !("reaction_window" in decision)) return [];
  const result = engine?.triggerNamed(decision.reaction_window.trigger);
  if (!result) return [];
  if ("ok" in result) return result.ok;
  console.warn(`The engine would not name the Trigger's Units: ${result.failure}`);
  return [];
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
  supply: SupplyReport | null,
  named: readonly number[],
): Omit<SideModel, "cards"> {
  const decision = view.decisions.at(-1);
  const body = decision && Object.values(decision)[0];
  const groups: SideModel["groups"] = { deployed: [], reserved: [], destroyed: [] };
  const currents = new Map(supply?.units.map((entry) => [entry.unit, entry.current]));
  for (const unit of view.units) {
    if (unit.owner !== player) continue;
    const profile = profileOf(content, unit);
    const active = named.includes(unit.id);
    const model = {
      ...unitModel(unit, profile, active, currents.get(unit.id) ?? null),
      activated: isSpent(unit, view),
    };
    if (!unit.deployed) groups.reserved.push(model);
    else if (model.models_alive === 0) groups.destroyed.push(model);
    else groups.deployed.push(model);
  }
  const seat = supply?.players[player];
  return {
    reserves_hidden: view.players?.[player]?.reserves_hidden ?? 0,
    active: body?.player === player,
    fielded_supply: seat?.fielded ?? null,
    available_supply: seat?.available == null ? null : Math.max(seat.available, 0),
    groups,
  };
}

function profileOf(content: ContentData, unit: Unit): UnitProfile {
  const profile = byId(content.units, unit.profile);
  if (!profile) throw new Error(`No unit data for ${unit.profile}.`);
  return profile;
}

// A Unit in Reserves lists no Models: it shows at its starting Models. A deployed Unit with none
// is destroyed. Full strength is what the List fields; a view without that count (the preview
// catalogue) stands at the profile's largest Composition Option.
function unitModel(
  unit: Pick<Unit, "id" | "deployed" | "models"> &
    Partial<Pick<Unit, "statuses" | "effects">> & {
      model_count_starting?: number;
      upgrades?: Unit["upgrades"];
      damage?: number;
    },
  profile: UnitProfile,
  triggered: boolean,
  supply: number | null,
): UnitModel {
  const in_reserves = !unit.deployed && unit.models.length === 0;
  const full = unit.model_count_starting || largest(profile).models;
  const alive = in_reserves ? full : unit.models.length;
  return {
    id: unit.id,
    name: nameWithStatus(profile.name, unit),
    faction: profile.faction,
    models_alive: alive,
    models_max: full,
    supply,
    upgrades: profile.upgrades.filter((each) => unit.upgrades?.includes(each.id)),
    damage: unit.damage ?? 0,
    profile,
    state: alive === 0 ? "off" : triggered ? "active" : "normal",
    activated: false,
  };
}

/** What the Mission chip's ⓘ shows: the card's name and its text, a line each. */
export interface ChipInfo {
  name: string;
  lines: string[];
}

export function missionChip(card: MissionCard): ChipInfo {
  const { parameters_text, scoring_text, additional_text } = card;
  const lines = [parameters_text, scoring_text, additional_text];
  return { name: card.name, lines: lines.filter(Boolean) };
}

function cardModels(content: ContentData, cards: SideCards, held: CardState[]): CardModel[] {
  const faction = content.faction_cards.filter((card) => card.id === cards.faction_card);
  const tactical = cards.tactical_cards.flatMap((id) =>
    content.tactical_cards.filter((card) => card.id === id),
  );
  const creep = content.creep_cards.filter((card) => card.id === cards.creep_card);
  const virus = content.virus_cards.filter((card) => card.id === cards.virus_card);
  const models = [
    ...[...faction, ...tactical].map(resourceCardModel),
    ...[...creep, ...virus].map((card) => cardModel(card)),
  ];
  return withStatus(models, held);
}

// A List may hold two of a Tactical Card, so each state answers for one of them.
function withStatus(models: CardModel[], held: CardState[]): CardModel[] {
  const taken = new Set<number>();
  return models.map((model) => {
    const index = held.findIndex(
      ({ card }, at) => !taken.has(at) && Object.values(card)[0] === model.id,
    );
    if (index < 0) return model;
    taken.add(index);
    return { ...model, index, status: held[index]?.exhausted ? "spent" : model.status };
  });
}

function cardModel(
  card: { id: string; name: string; abilities: AbilityText[] },
  resource?: { value: number; name: string },
): CardModel {
  return {
    id: card.id,
    index: null,
    name: card.name,
    worth: resource ? `${resource.value} ${resource.name}` : null,
    value: resource?.value ?? null,
    abilities: card.abilities.map(({ name, text }) => ({ name, text })),
    status: "ready",
  };
}

function resourceCardModel(card: FactionCard | TacticalCard): CardModel {
  return cardModel(card, { value: card.resource, name: RESOURCE_NAMES[card.faction] });
}

/** Every Faction, Tactical, Creep and Virus Card of the Content Data, for `/dev/cards`. */
export function allCardModels(content: ContentData): CardModel[] {
  return [
    ...content.faction_cards.map(resourceCardModel),
    ...content.tactical_cards.map(resourceCardModel),
    ...content.creep_cards.map((card) => cardModel(card)),
    ...content.virus_cards.map((card) => cardModel(card)),
  ];
}

/**
 * Every Unit profile at full strength, as the in-game Unit row shows it. Its Supply is what the
 * engine prices that Composition Option at; null until the engine has loaded.
 */
export function allUnitModels(content: ContentData, engine: Engine | null): UnitModel[] {
  return content.units.map((profile, index) => {
    const models = largest(profile).models;
    const priced = engine?.listTotals({
      rules_version: engineVersionOf(content.rules_version),
      table_settings: { scale: "standard" },
      units: [{ profile: profile.id, models, upgrades: [] }],
      tactical_cards: [],
      creep_card: null,
      virus_card: null,
    });
    const supply = priced && "ok" in priced ? (priced.ok.units[0]?.supply ?? null) : null;
    return unitModel({ id: index, deployed: false, models: [] }, profile, false, supply);
  });
}

function largest(profile: UnitProfile) {
  const option = profile.composition.at(-1);
  if (!option) throw new Error(`${profile.name} has no Composition Option.`);
  return option;
}
