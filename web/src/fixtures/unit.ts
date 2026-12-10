// The developer fixture's Units are short of the fields the engine now always sends: this fills
// them in. `blank` is typed as a whole Unit, so a field added to the engine view fails the build
// until it gets a value here.
import type { Model, Statuses, Unit } from "../gen/engine";

const noStatuses = (): Statuses => ({
  burrowed: false,
  hidden: false,
  siege_mode: false,
  stationary: false,
  shielded: false,
  infestation: false,
});

const blank = (): Unit => ({
  id: 0,
  owner: 0,
  profile: "marine",
  deployed: true,
  models: [],
  upgrades: [],
  damage: 0,
  destroyed: false,
  activated_in: null,
  statuses: noStatuses(),
  statuses_own: noStatuses(),
  effects: [],
  used_round: [],
  used_game: [],
  in_coherency: true,
  disengage_penalty: false,
  carrying_marker: null,
  model_count_starting: 0,
  first_model_removed: false,
  weapons_fired: [],
  deployed_round: 0,
  summoned_by: null,
  morphed: false,
  revealed: false,
});

type RawModel = Omit<Model, "facing"> & { facing?: number };
type RawUnit = Partial<Omit<Unit, "models">> & { models?: RawModel[] };

/** `raw` with every field a Unit has; Models face 0 where the fixture names no facing. */
export function fixtureUnit(raw: RawUnit): Unit {
  const unit = { ...blank(), ...raw } as Unit;
  unit.models = (raw.models ?? []).map((model) => ({ ...model, facing: model.facing ?? 0 }));
  return unit;
}
