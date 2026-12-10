// An attack being picked: the weapon, then the Unit it is aimed at.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { BlastCover, GameView, Model, Point, TargetOption, Unit } from "../../gen/engine";
import { blast_template_inches, units_per_inch } from "../../gen/limits";
import { baseReach } from "../board/battlefield";
import type { LeadingModelDrag } from "../board/board-state";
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
  /** Where the template is slid to on that Model's base; null: centred. */
  at: Point | null;
  failure: string | null;
}

export function createAttackPick(options: AttackPickOptions) {
  const held = createHeld<Pick>();
  /** The Model the target was aimed by when a drag began: what a cancelled drag returns to. */
  let grabbed: number | null | undefined;
  const arm = (pick: Pick, weapon: WeaponChoice) => {
    options.stage(null);
    const found = targetsOf(options, pick, weapon.slot);
    held.set({ ...pick, weapon, target: null, model: null, at: null, ...found });
  };
  const aim = (unit: number, world: Point | null = null) => {
    const pick = held.now();
    const found = pick?.targets.find((target) => target.unit === unit);
    if (pick === null || pick.weapon === null || found === undefined) return false;
    const model = world === null ? null : nearestModel(options.view(), unit, world);
    held.set({ ...pick, target: unit, model, at: null });
    const { spotter, uses } = found;
    const weapon = pick.weapon.slot;
    const staged = { kind: pick.kind, unit: pick.unit, weapon, target: unit, spotter, uses };
    options.stage({ ...staged, target_model: model, template_at: null });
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
    blast: () => coverOf(options, held.read()),
    /** The target's Models are dragged to slide the template (R-178). */
    draggable: (unit: Unit) => {
      const pick = held.read();
      return pick !== null && pick.target === unit.id && coverOf(options, pick) !== null;
    },
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      const pick = held.now();
      const base = options.view().units.find((other) => other.id === unit)?.models[leading_model];
      if (pick === null || pick.target !== unit || base === undefined) return;
      if (grabbed === undefined) grabbed = pick.model;
      const cancelled = phase === "cancel";
      const at = cancelled ? null : slid(base, template_radius, to);
      const model = cancelled ? grabbed : leading_model;
      if (phase !== "move") grabbed = undefined;
      held.set({ ...pick, model, at });
      const found = pick.targets.find((target) => target.unit === unit);
      if (pick.weapon === null || found === undefined) return;
      const { spotter, uses } = found;
      const staged = { kind: pick.kind, unit: pick.unit, weapon: pick.weapon.slot, target: unit };
      options.stage({ ...staged, spotter, uses, target_model: model, template_at: at });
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

/** World units: a Blast Template is `blast_template_inches` across. */
const template_radius = (blast_template_inches * units_per_inch) / 2;

function coverOf(options: AttackPickOptions, pick: Pick | null): BlastCover | null {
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
    template_at: pick.at,
  });
  return "ok" in answer && answer.ok.units.length > 0 ? answer.ok : null;
}

/**
 * `to` held within where the template still covers the Model's base as much as it can: within
 * the difference of the two radii of the base's centre. Rounded toward the centre, so the
 * engine's integer check holds.
 */
export function slid(model: Model, radius: number, to: Point): Point {
  const { position } = model;
  const slack = Math.abs(radius - baseReach(model.base));
  const [dx, dy] = [to.x - position.x, to.y - position.y];
  const apart = Math.hypot(dx, dy);
  if (apart <= slack) return to;
  const scale = slack / apart;
  return { x: position.x + Math.trunc(dx * scale), y: position.y + Math.trunc(dy * scale) };
}

function startOf(options: AttackPickOptions, unit: number, kind: AttackKind): Pick {
  const pick = { unit, kind, weapon: null, targets: [], target: null, model: null, at: null };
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
