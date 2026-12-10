// An attack being picked: the weapon, then the Unit it is aimed at.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { BlastCover, GameView, Point, TargetOption } from "../../gen/engine";
import { createHeld, type Menu } from "./menu";
import { unitName } from "./prompt";
import type { AttackKind, Staged } from "./staged";
import { type WeaponChoice, weaponsFor } from "./weapons";

export interface AttackPickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  content: () => ContentData;
  stage: (staged: Staged | null) => void;
}

interface Pick {
  unit: number;
  kind: AttackKind;
  weapons: WeaponChoice[];
  weapon: WeaponChoice | null;
  targets: TargetOption[];
  target: number | null;
  /** The Model of the target a Blast Template is centred on; null: the engine picks. */
  model: number | null;
  failure: string | null;
}

export function createAttackPick(options: AttackPickOptions) {
  const held = createHeld<Pick>();
  const arm = (pick: Pick, weapon: WeaponChoice) => {
    options.stage(null);
    const found = targetsOf(options, pick, weapon.slot);
    held.set({ ...pick, weapon, target: null, model: null, ...found });
  };
  const aim = (unit: number, world: Point | null = null) => {
    const pick = held.now();
    const found = pick?.targets.find((target) => target.unit === unit);
    if (pick === null || pick.weapon === null || found === undefined) return false;
    const model = world === null ? null : nearestModel(options.view(), unit, world);
    held.set({ ...pick, target: unit, model });
    const { spotter, uses } = found;
    const weapon = pick.weapon.slot;
    const staged = { kind: pick.kind, unit: pick.unit, weapon, target: unit, spotter, uses };
    options.stage({ ...staged, target_model: model });
    return true;
  };

  return {
    start(unit: number, kind: AttackKind) {
      const pick = startOf(options, unit, kind);
      held.set(pick);
      const [only, ...others] = pick.weapons;
      if (only !== undefined && others.length === 0) arm(pick, only);
    },
    drop: () => held.set(null),
    tap: aim,
    /** The Blast Template of the aim so far: null for a weapon with none. */
    blast(): BlastCover | null {
      const pick = held.read();
      const engine = options.engine();
      if (pick === null || pick.weapon === null || pick.target === null || engine === null) {
        return null;
      }
      const found = pick.targets.find((target) => target.unit === pick.target);
      const answer = engine.blastCover(options.view(), null, {
        unit: pick.unit,
        weapon: pick.weapon.slot,
        target: pick.target,
        spotter: found?.spotter ?? null,
        close_ranks: null,
        targets: [],
        uses: found?.uses ?? null,
        target_model: pick.model,
      });
      return "ok" in answer && answer.ok.units.length > 0 ? answer.ok : null;
    },
    marked: () => held.read()?.targets.map((target) => target.unit) ?? [],
    menu(): Menu | null {
      const pick = held.read();
      if (pick === null) return null;
      const weapons = pick.weapons.map((weapon) => ({
        label: weapon.name,
        selected: pick.weapon?.slot === weapon.slot,
        choose: () => arm(pick, weapon),
      }));
      const targets = pick.targets.map((target) => ({
        label: targetLabel(options, pick.weapon?.name ?? "", target),
        selected: pick.target === target.unit,
        choose: () => void aim(target.unit),
      }));
      return { rows: [weapons, targets], note: noteOf(pick) };
    },
  };
}

function startOf(options: AttackPickOptions, unit: number, kind: AttackKind): Pick {
  const pick = { unit, kind, weapon: null, targets: [], target: null, model: null };
  const engine = options.engine();
  const view = options.view();
  const profile = view.units.find((other) => other.id === unit)?.profile;
  if (engine === null || profile === undefined) return { ...pick, weapons: [], failure: null };
  const slots = engine.unitWeapons(view, unit);
  if ("failure" in slots) return { ...pick, weapons: [], failure: slots.failure };
  const phase = kind === "ranged_attack" ? "assault" : "combat";
  const weapons = weaponsFor(options.content(), profile, slots.ok, phase);
  return { ...pick, weapons, failure: null };
}

function targetsOf(
  options: AttackPickOptions,
  pick: Pick,
  weapon: number,
): { targets: TargetOption[]; failure: string | null } {
  const engine = options.engine();
  if (engine === null) return { targets: [], failure: null };
  const found = engine.validTargets(options.view(), pick.unit, weapon);
  if ("failure" in found) return { targets: [], failure: found.failure };
  return { targets: found.ok, failure: null };
}

function targetLabel(options: AttackPickOptions, weapon: string, target: TargetOption): string {
  const name = unitName(options.content(), options.view(), target.unit);
  return `${weapon} at ${name}: ${target.dice} dice`;
}

function noteOf(pick: Pick): string | null {
  if (pick.failure !== null) return pick.failure;
  if (pick.weapons.length === 0) return "This Unit has no weapon for this attack.";
  if (pick.weapon === null) return "Pick a weapon.";
  if (pick.targets.length > 0) return null;
  if (pick.kind === "ranged_attack") return "This weapon has no target.";
  return "No enemy Unit is Engaged with it.";
}

/** The Model of `unit` nearest `world`: where a Blast Template is centred. */
function nearestModel(view: GameView, unit: number, world: Point): number | null {
  const models = view.units.find((other) => other.id === unit)?.models ?? [];
  let best: number | null = null;
  let best_distance = Number.POSITIVE_INFINITY;
  models.forEach((model, index) => {
    const distance = Math.hypot(model.position.x - world.x, model.position.y - world.y);
    if (distance < best_distance) [best, best_distance] = [index, distance];
  });
  return best;
}
