// An attack being picked: the weapon, then the Unit it is aimed at.
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { BlastCover, GameView, Model, Point, TargetOption, Unit } from "../../gen/engine";
import { blast_template_inches, units_per_inch } from "../../gen/limits";
import {
  baseHalfWidth,
  baseReach,
  coversMost,
  engineSpines,
  nearestOnSpine,
  type Spine,
} from "../board/base-shape";
import type { LeadingModelDrag } from "../board/board-state";
import { createHeld, type Menu } from "./menu";
import { unitName } from "../unit-name";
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
  /** Flamer Template weapons: how many Models attack with the template. */
  flamers: number;
  failure: string | null;
}

export function createAttackPick(options: AttackPickOptions) {
  const held = createHeld<Pick>();
  /** The Model the target was aimed by when a drag began: what a cancelled drag returns to. */
  let grabbed: number | null | undefined;
  const arm = (pick: Pick, weapon: WeaponChoice) => {
    options.stage(null);
    const found = targetsOf(options, pick, weapon.slot);
    held.set({ ...pick, weapon, target: null, model: null, at: null, flamers: 0, ...found });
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
    options.stage({
      ...staged,
      target_model: model,
      template_at: null,
      flamers: modelsOf(pick.flamers),
    });
    return true;
  };

  return {
    start(unit: number, kind: AttackKind) {
      const pick = startOf(options, unit, kind);
      held.set(pick);
      // The first weapon is the default; the weapons row shows only when there is a choice.
      const [first] = pick.weapons;
      if (first !== undefined) arm(pick, first);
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
      options.stage({
        ...staged,
        spotter,
        uses,
        target_model: model,
        template_at: at,
        flamers: modelsOf(pick.flamers),
      });
    },
    marked: () => held.read()?.targets.map((target) => target.unit) ?? [],
    menu(): Menu | null {
      const pick = held.read();
      if (pick === null) return null;
      return menuOf(options, pick, {
        arm: (weapon) => arm(pick, weapon),
        aim: (unit) => void aim(unit),
        flame: (count) => flame(options, held, pick, count),
      });
    },
  };
}

function menuOf(
  options: AttackPickOptions,
  pick: Pick,
  choices: {
    arm: (weapon: WeaponChoice) => void;
    aim: (unit: number) => void;
    flame: (count: number) => void;
  },
): Menu {
  const weapons = pick.weapons.map((weapon) => ({
    label: weapon.name,
    selected: pick.weapon?.slot === weapon.slot,
    choose: () => choices.arm(weapon),
    fires: false as const,
  }));
  const flaming = flamerRow(pick, choices.flame);
  const targets = pick.targets.map((target) => ({
    label: targetLabel(options, pick.weapon?.name ?? "", target),
    selected: pick.target === target.unit,
    choose: () => choices.aim(target.unit),
  }));
  const rows: Menu["rows"] = [weapons.length > 1 ? weapons : [], targets];
  if (flaming.length > 1) rows.push(flaming);
  return { rows, note: noteOf(pick) };
}

// ponytail: the first `count` Models flame; the engine refuses one that is not in the pool.
const modelsOf = (count: number) => Array.from({ length: count }, (_, model) => model);

function flame(
  options: AttackPickOptions,
  held: ReturnType<typeof createHeld<Pick>>,
  pick: Pick,
  flamers: number,
) {
  held.set({ ...pick, flamers });
  const found = pick.targets.find((target) => target.unit === pick.target);
  if (pick.weapon === null || found === undefined || pick.target === null) return;
  const { spotter, uses } = found;
  const staged = { kind: pick.kind, unit: pick.unit, weapon: pick.weapon.slot, spotter, uses };
  const [target_model, template_at] = [pick.model, pick.at];
  options.stage({
    ...staged,
    target: pick.target,
    target_model,
    template_at,
    flamers: modelsOf(flamers),
  });
}

function flamerRow(pick: Pick, choose: (count: number) => void) {
  const most = pick.weapon?.flamer_models ?? 0;
  return Array.from({ length: most + 1 }, (_, count) => ({
    label: count === 0 ? "No Flamer Template" : `${count} Flamer Template`,
    selected: pick.flamers === count,
    choose: () => choose(count),
    fires: false as const,
  }));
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
    flamers: [],
  });
  return "ok" in answer && answer.ok.units.length > 0 ? answer.ok : null;
}

/**
 * `to` held within where the template still covers the Model's base as much as it can, as the
 * engine's `template.coversMost` has it: a template at least as wide as the base's reach covers
 * the base whole, so its centre is within `radius - half width` of each end of the base's spines
 * (a round base: one end, so a disc); a smaller one lies wholly within the base, so its centre is
 * within `half width - radius` of a spine. Rounded toward the centre of a round base, so the
 * engine's integer check holds; an oval or cross keeps one unit back from its edge instead.
 */
export function slid(model: Model, radius: number, to: Point): Point | null {
  const { position, base, facing } = model;
  const found = slidFloat(model, radius, to);
  if (found === null) return null;
  // Whatever the float geometry rounded to, the engine's integer rule has the last word: step
  // one unit at a time toward the centre until it passes.
  const at = { ...found };
  for (let step = 0; step <= 2 * (baseReach(base) + radius); step++) {
    if (coversMost(base, position, facing, radius, at)) return at;
    at.x += Math.sign(position.x - at.x);
    at.y += Math.sign(position.y - at.y);
  }
  return null;
}

/** `slid` in floats, rounded; the integer check is `slid`'s. */
function slidFloat(model: Model, radius: number, to: Point): Point | null {
  const { position, base, facing } = model;
  const round = "circle" in base;
  const margin = round ? 0 : 1;
  const spines = engineSpines(base, position, facing);
  const found =
    radius >= baseReach(base)
      ? nearestWithinAll(
          spines.flatMap((spine) => (round ? [spine.a] : [spine.a, spine.b])),
          radius - baseHalfWidth(base) - margin,
          to,
        )
      : nearestWithinArm(spines, baseHalfWidth(base) - radius - margin, to);
  // ponytail: a template wider than an oval's width but shorter than its length fits neither
  // way, and the engine refuses every placement of it; no base in the data is so shaped. No
  // legal centre: null, which the drag sends as a template centred on the Model.
  if (found === null) return null;
  if (found === to) return to;
  if (!round) return { x: Math.round(found.x), y: Math.round(found.y) };
  return {
    x: position.x + Math.trunc(found.x - position.x),
    y: position.y + Math.trunc(found.y - position.y),
  };
}

/** The point nearest `to` within `rho` of every centre (a lens for two); null when none is. */
function nearestWithinAll(centres: Point[], rho: number, to: Point): Point | null {
  if (rho < 0) return null;
  const tolerance = 1e-6;
  const inside = (point: Point) =>
    centres.every(
      (centre) => Math.hypot(point.x - centre.x, point.y - centre.y) <= rho + tolerance,
    );
  if (inside(to)) return to;
  // The nearest point of a convex lens is `to` pulled onto one disc's edge, or a corner.
  const candidates: Point[] = [];
  centres.forEach((centre, index) => {
    const apart = Math.hypot(to.x - centre.x, to.y - centre.y);
    const scale = apart === 0 ? 0 : rho / apart;
    candidates.push({
      x: centre.x + (to.x - centre.x) * scale,
      y: centre.y + (to.y - centre.y) * scale,
    });
    for (const other of centres.slice(index + 1)) candidates.push(...corners(centre, other, rho));
  });
  let best: Point | null = null;
  let best_apart = Number.POSITIVE_INFINITY;
  for (const candidate of candidates.filter(inside)) {
    const apart = Math.hypot(candidate.x - to.x, candidate.y - to.y);
    if (apart < best_apart) [best, best_apart] = [candidate, apart];
  }
  return best;
}

/** Where the edges of two discs of radius `rho` cross. */
function corners(a: Point, b: Point, rho: number): Point[] {
  const [dx, dy] = [b.x - a.x, b.y - a.y];
  const apart = Math.hypot(dx, dy);
  if (apart === 0 || apart > 2 * rho) return [];
  const half = Math.sqrt(Math.max(rho * rho - (apart * apart) / 4, 0));
  const [mx, my] = [a.x + dx / 2, a.y + dy / 2];
  const [px, py] = [(-dy / apart) * half, (dx / apart) * half];
  return [
    { x: mx + px, y: my + py },
    { x: mx - px, y: my - py },
  ];
}

/** The point nearest `to` within `rho` of any one spine; null when `rho` is negative. */
function nearestWithinArm(spines: Spine[], rho: number, to: Point): Point | null {
  if (rho < 0) return null;
  let best: Point | null = null;
  let best_apart = Number.POSITIVE_INFINITY;
  for (const spine of spines) {
    const near = nearestOnSpine(to, spine);
    const apart = Math.hypot(to.x - near.x, to.y - near.y);
    if (apart <= rho) return to;
    const scale = rho / apart;
    const held = { x: near.x + (to.x - near.x) * scale, y: near.y + (to.y - near.y) * scale };
    const moved = Math.hypot(held.x - to.x, held.y - to.y);
    if (moved < best_apart) [best, best_apart] = [held, moved];
  }
  return best;
}

function startOf(options: AttackPickOptions, unit: number, kind: AttackKind): Pick {
  const pick = {
    unit,
    kind,
    weapon: null,
    targets: [],
    target: null,
    model: null,
    at: null,
    flamers: 0,
  };
  const engine = options.engine();
  const view = options.view();
  const profile = byId(view.units, unit)?.profile;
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

/** The Model of `unit` nearest `world`: the one a tap on the Unit means. */
export function nearestModel(view: GameView, unit: number, world: Point): number | null {
  const models = view.units.find((other) => other.id === unit)?.models ?? [];
  let best: number | null = null;
  let best_distance = Number.POSITIVE_INFINITY;
  models.forEach((model, index) => {
    const distance = Math.hypot(model.position.x - world.x, model.position.y - world.y);
    if (distance < best_distance) [best, best_distance] = [index, distance];
  });
  return best;
}
