// An attack being picked: the weapon, then the Unit it is aimed at.
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  AbilityId,
  BlastCover,
  GameView,
  LeaderPath,
  Model,
  Point,
  TargetOption,
  Unit,
} from "../../gen/engine";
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
import { textOf } from "./ability-info";
import { createHeld, type Menu } from "./menu";
import { unitName } from "../unit-name";
import type { AttackKind, Staged } from "./staged";
import { type WeaponChoice, weaponsFor } from "./weapons";

// The Reactions that change what an attack may be aimed at, in the order they are asked about.
const targeting_reactions: readonly AbilityId[] = ["shaped_blast", "smart_shells"];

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
  /** A Close Ranks goes first: nothing is staged until its end and a target are both picked. */
  ranks: boolean;
  end: LeaderPath | null;
  /** The targeting Reactions still to be asked about; no target is taken until none are. */
  asks: AbilityId[];
  /** The Reaction the player said yes to: the only one an attack may name (R-129). */
  uses: AbilityId | null;
  declined: AbilityId[];
}

type RanksEnd = Extract<Staged, { kind: "close_ranks" }>;

export function createAttackPick(options: AttackPickOptions) {
  const held = createHeld<Pick>();
  /** The Model the target was aimed by when a drag began: what a cancelled drag returns to. */
  let grabbed: number | null | undefined;
  const hold = (pick: Pick) => {
    held.set(pick);
    options.stage(stagedOf(pick, options.view()));
  };
  const arm = (pick: Pick, weapon: WeaponChoice) => {
    options.stage(null);
    const found = targetsOf(options, pick, weapon.slot);
    const fresh = { target: null, model: null, at: null, uses: null, declined: [], flamers: 0 };
    const armed = { ...pick, ...fresh, weapon, asks: [], ...found };
    held.set({ ...armed, ...asksOf(options, armed, weapon) });
  };
  const aim = (unit: number, world: Point | null = null) => {
    const pick = held.now();
    if (pick === null || pick.weapon === null) return false;
    const found = offered(pick).find((target) => target.unit === unit);
    if (found === undefined) return false;
    const model = world === null ? null : nearestModel(options.view(), unit, world);
    hold({ ...pick, target: unit, model, at: null });
    return true;
  };

  return {
    start(unit: number, kind: AttackKind, ranks = false) {
      const pick = { ...startOf(options, unit, kind), ranks, end: null };
      held.set(pick);
      // The first weapon is the default; the weapons row shows only when there is a choice.
      const [first] = pick.weapons;
      if (first !== undefined) arm(pick, first);
    },
    drop: () => held.set(null),
    /** The Leading Model's end of the Close Ranks; null takes it back. */
    closeRanks(to: RanksEnd | null) {
      const pick = held.now();
      if (pick === null) return;
      hold({ ...pick, end: to === null ? null : leaderPath(to) });
    },
    tap: (unit: number, world: Point | null = null) =>
      aim(unit, world) || awaited(options.view(), held.now(), unit),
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
      hold({ ...pick, model, at });
    },
    marked: () => {
      const pick = held.read();
      return pick === null ? [] : offered(pick).map((target) => target.unit);
    },
    badges: () => badgesOf(held.read()),
    menu: () => menuOf(options, held, arm, aim, hold),
  };
}

/** An enemy tapped while a Reaction is still asked about: the tap must not drop the attack. */
function awaited(view: GameView, pick: Pick | null, unit: number): boolean {
  if (pick === null || pick.asks.length === 0) return false;
  return byId(view.units, unit)?.owner !== byId(view.units, pick.unit)?.owner;
}

function menuOf(
  options: AttackPickOptions,
  held: ReturnType<typeof createHeld<Pick>>,
  arm: (pick: Pick, weapon: WeaponChoice) => void,
  aim: (unit: number) => boolean,
  hold: (pick: Pick) => void,
): Menu | null {
  const pick = held.read();
  if (pick === null) return null;
  const [ask] = pick.asks;
  if (ask !== undefined) return askMenu(options, pick, ask, held.set);
  const weapons = pick.weapons.map((weapon) => ({
    label: weapon.name,
    selected: pick.weapon?.slot === weapon.slot,
    // The end of a Close Ranks may have been picked since this row was made.
    choose: () => arm(held.now() ?? pick, weapon),
    fires: false as const,
  }));
  const targets = offered(pick).map((target) => ({
    label: targetLabel(options, pick, target),
    selected: pick.target === target.unit,
    choose: () => void aim(target.unit),
    onBoard: true as const,
  }));
  const flaming = flamerRow(pick, (flamers) => hold({ ...(held.now() ?? pick), flamers }));
  const rows: Menu["rows"] = [weapons.length > 1 ? weapons : [], targets];
  if (flaming.length > 1) rows.push(flaming);
  return { rows, note: noteOf(pick) };
}

/** `count` of the Models that act against the target, the nearest to it first. */
function flamersOf(view: GameView, pick: Pick, target: TargetOption, count: number): number[] {
  if (count === 0) return [];
  const models = (id: number) => byId(view.units, id)?.models ?? [];
  const goal = models(target.unit);
  const gap = (model: number) =>
    Math.min(
      ...goal.map((other) =>
        Math.hypot(
          other.position.x - (models(pick.unit)[model]?.position.x ?? 0),
          other.position.y - (models(pick.unit)[model]?.position.y ?? 0),
        ),
      ),
    );
  return [...target.acting].sort((a, b) => gap(a) - gap(b)).slice(0, count);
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

/** Over the aimed Unit, the dice the attack rolls. */
function badgesOf(pick: Pick | null): { unit: number; text: string }[] {
  const found = pick?.targets.find((target) => target.unit === pick.target);
  // A Close Ranks moves first: the dice from where the Unit stands now would mislead.
  return found === undefined || pick?.ranks ? [] : [{ unit: found.unit, text: String(found.dice) }];
}

/** The aim so far as a Staged Action; null while a part of it is still to pick. */
function stagedOf(pick: Pick, view: GameView): Staged | null {
  const found = pick.targets.find((target) => target.unit === pick.target);
  if (pick.weapon === null || found === undefined || (pick.ranks && pick.end === null)) return null;
  const { kind, unit, model, at, end, declined } = pick;
  // A yes is spent only on a target that needs it: the Reaction is once per game.
  const { spotter, uses } = found;
  const aimed = {
    kind,
    unit,
    weapon: pick.weapon.slot,
    target: found.unit,
    spotter,
    uses,
  };
  if (declined.length > 0) Object.assign(aimed, { declined });
  const flamers = flamersOf(view, pick, found, pick.flamers);
  return { ...aimed, target_model: model, template_at: at, close_ranks: end, flamers };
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

function leaderPath({ leader, to, facing }: RanksEnd): LeaderPath {
  const none = { waypoints: [], followers: [], follower_facings: [], towards: null };
  return { leader, to, ...none, facing: facing ?? null };
}

/** The targeting Reactions the Unit may use now; none where the weapon has nothing to aim at. */
function asksOf(
  options: AttackPickOptions,
  pick: Pick,
  weapon: WeaponChoice,
): { asks?: AbilityId[]; failure?: string } {
  const [first] = pick.targets;
  const player = byId(options.view().units, pick.unit)?.owner;
  if (pick.kind !== "ranged_attack" || first === undefined || player === undefined) return {};
  // Which target the Trigger names does not matter to these: they ask only about the attacker.
  const declared = { unit: pick.unit, weapon: weapon.id, target: first.unit, redirectable: [] };
  const found = options
    .engine()
    ?.eligibleReactions(options.view(), player, { attack_declared: declared });
  if (found === undefined) return {};
  if ("failure" in found) return { failure: found.failure };
  const asks = targeting_reactions.filter((id) =>
    found.ok.some(
      ({ owner, ability }) => ability === id && "unit" in owner && owner.unit === pick.unit,
    ),
  );
  return { asks };
}

/** The targets open to the player, given what was said yes to; none while still asking. */
function offered(pick: Pick): TargetOption[] {
  if (pick.asks.length > 0) return [];
  return pick.targets.filter((target) => target.uses === null || target.uses === pick.uses);
}

function askMenu(
  options: AttackPickOptions,
  pick: Pick,
  ask: AbilityId,
  set: (next: Pick) => void,
): Menu {
  const view = options.view();
  const owner = { unit: pick.unit };
  const name =
    textOf(options.content(), view, byId(view.units, pick.unit)?.owner ?? 0, owner, ask)?.name ??
    ask;
  // One Reaction per Activation, so a yes ends the asking.
  const answered = (next: Partial<Pick>) => () => set({ ...pick, ...next });
  const row = [
    { label: `Use ${name}`, selected: false, choose: answered({ asks: [], uses: ask }) },
    {
      label: `Don't use ${name}`,
      selected: false,
      choose: answered({ asks: pick.asks.slice(1), declined: [...pick.declined, ask] }),
    },
  ].map((entry) => ({ ...entry, fires: false as const }));
  return { rows: [row], note: `Use ${name} for this Ranged Attack? (Reaction, Once per Game)` };
}

function startOf(
  options: AttackPickOptions,
  unit: number,
  kind: AttackKind,
): Omit<Pick, "ranks" | "end"> {
  const aimless = { weapon: null, targets: [], target: null, model: null, at: null, flamers: 0 };
  const pick = { unit, kind, ...aimless, asks: [], uses: null, declined: [] };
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

function targetLabel(options: AttackPickOptions, pick: Pick, target: TargetOption): string {
  const name = unitName(options.content(), options.view(), target.unit);
  const at = `${pick.weapon?.name ?? ""} at ${name}`;
  return pick.ranks ? at : `${at}: ${target.dice} dice`;
}

function noteOf(pick: Pick): string | null {
  if (pick.failure !== null) return pick.failure;
  if (pick.weapons.length === 0) return "This Unit has no weapon for this attack.";
  if (pick.weapon === null) return "Pick a weapon.";
  if (offered(pick).length > 0) {
    return pick.ranks && pick.end === null ? "Move the Leading Model, then pick a target." : null;
  }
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
