import type { GameView, MissionMarker, Player, Unit } from "../gen/engine";
import fixture from "./game_view.json";
import { fixtureUnit } from "./unit";

// The fixture only has deployed Units: add a reserved and a destroyed one to show every state.
const raw = fixture as unknown as Pick<
  GameView,
  "rules_version" | "round" | "phase" | "map" | "decisions"
> & {
  units: Parameters<typeof fixtureUnit>[0][];
};
// The engine reads exactly five markers and two owed activations.
const marker = (): MissionMarker => ({
  position: { x: 0, y: 0 },
  on_battlefield: false,
  activated: false,
  controller: null,
  controller_round_start: null,
  activated_round: 0,
  sabotage_level: 0,
});
const player = (): Player => ({
  colour: null,
  faction_card: null,
  cards: [],
  victory_points: 0,
  victory_points_supply: 0,
  score_log: [],
  supply_lost_round: 0,
  passed: false,
  reaction_used: false,
  reserves_hidden: null,
  edges_denied: [],
});
// The fixture predates these view fields; the engine always sends them.
const base: GameView = {
  stage: "playing",
  mission: null,
  deployment: null,
  roster: "open",
  players: [player(), player()],
  first_player: 0,
  first_player_locked: true,
  active_player: 0,
  removed_terrain: [],
  markers: Array.from({ length: 5 }, marker),
  tokens: [],
  result: null,
  next_activation: null,
  activations_owed: [0, 0],
  unit_id_next: 7,
  token_id_next: 1,
  charge: null,
  effect_options: [],
  choice_options: [],
  ...raw,
  units: raw.units.map(fixtureUnit),
};
const [marines, marauders] = base.units as [Unit, Unit];
// The fixture's Units are completed (statuses, facing; every Base round): add a Hydralisk (oval)
// and a Raven (cross) turned different ways, to see the shapes drawn and hit.
const oval = { oval: { radius: 79, half_spine: 118 } };
const cross = { cross: { radius: 4, half_spine: 193 } };
const shaped = (
  id: number,
  y: number,
  profile: Unit["profile"],
  shape: Unit["models"][number]["base"],
) => ({
  ...marines,
  id,
  profile,
  owner: 0,
  models: [
    { position: { x: 1400, y: y }, base: shape, facing: 0, damage: 0 },
    { position: { x: 1700, y: y }, base: shape, facing: 16, damage: 0 },
    { position: { x: 2000, y: y }, base: shape, facing: 8, damage: 0 },
  ],
});
export const devGameView: GameView = {
  ...base,
  mission: "frontlines",
  deployment: "breach",
  units: [
    // The Marauder already activated this phase: drawn dimmed, its row marked.
    ...base.units.map((unit) =>
      unit === marauders ? { ...unit, activated_in: "movement" as const } : unit,
    ),
    { ...marauders, id: 3, owner: 0, deployed: false },
    { ...marines, id: 4, owner: 1, models: [] },
    shaped(5, 2300, "hydralisk", oval),
    shaped(6, 2800, "raven", cross),
  ],
};
