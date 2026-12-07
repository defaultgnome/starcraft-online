// What the side panels show, derived from the Game View and the Content Data.
import type { ContentData, UnitProfile } from "../gen/data";
import type { GameView, Phase, Unit } from "../gen/engine";

/** What the match bar knows about a player that the Game View does not carry. */
export interface PlayerInfo {
  name: string;
  list: string;
  vp: number | null;
  timer_ms: number | null;
}

export interface CardModel {
  id: string;
  name: string;
  worth: number;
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
): [SideModel, SideModel] {
  return [sideOf(view, content, 0, supply_max), sideOf(view, content, 1, supply_max)];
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
): SideModel {
  const decision = view.decisions.at(-1);
  const body = decision && Object.values(decision)[0];
  const trigger = body && "trigger_unit" in body ? body.trigger_unit : null;
  const groups: SideModel["groups"] = { deployed: [], reserved: [], destroyed: [] };
  const cards = new Map<string, CardModel>();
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
    cards.set(profile.id, cardModel(profile));
  }
  return {
    active: body?.player === player,
    fielded_supply,
    available_supply: supply_max === null ? null : Math.max(supply_max - fielded_supply, 0),
    cards: [...cards.values()],
    groups,
  };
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

// Every card reads "ready": the Game View does not expose activation state.
function cardModel(profile: UnitProfile): CardModel {
  return {
    id: profile.id,
    name: profile.name,
    worth: largest(profile).cost_minerals,
    abilities: profile.abilities.map((ability) => ability.name),
    status: "ready",
  };
}

// ponytail: the view does not carry the List's Composition Option, so the largest stands in.
function largest(profile: UnitProfile) {
  const option = profile.composition.at(-1);
  if (!option) throw new Error(`${profile.name} has no Composition Option.`);
  return option;
}
