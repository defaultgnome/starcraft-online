// An ability being aimed: what it is aimed at and paid with, and the Staged Action that makes.
import { byId } from "../../data/ids";
import type { ContentData } from "../../gen/data";
import type {
  AbilityId,
  AbilityOption,
  AbilityOwner,
  Base,
  Deploying,
  Discount,
  GameView,
  Point,
  Target,
  TokenKind,
  Unit,
  UnitProfileId,
} from "../../gen/engine";
import { baseOfProfile, standIn as standInOf } from "./reserve-base";
import type { Staged } from "./staged";

/** Soft limit: targets one command may name (engine `command_targets_max`). */
export const targets_max = 8;

/**
 * What the next tap or chip names. `path` is where the Leading Model goes; `consume` is the
 * Model removed to lower the cost; `none` is an ability that only asks to be confirmed.
 */
export type Aim = "unit" | "model" | "point" | "card" | "edge" | "path" | "consume" | "none";

/**
 * The abilities that set tokens at the points they are aimed at, each turned on its own (R-195);
 * the token each sets is what the ghost draws.
 */
// ponytail: a hand table like `template_abilities`; a field of the ability is the upgrade.
export const token_abilities: Readonly<Partial<Record<AbilityId, TokenKind>>> = {
  force_wall: "force_wall",
  telekinetic_push: "force_wall",
};

/** Where an ability moves its Unit: the Model that leads, the end, and the way it ends facing. */
export interface DraftPath {
  leader: number;
  to: Point;
  facing?: number | null;
  /** Bloodshard Blink: the Enemy Unit the PLACE goes Directly Towards. */
  towards?: number | null;
}

export interface Opening {
  mode: "use" | "react" | "input";
  /** The acting Unit; null where it is not known, or not yet named. */
  unit: number | null;
  owner: AbilityOwner;
  ability: AbilityId;
  /** What its targets are, as the engine says; null or unset: it names none. */
  target_kind?: Aim | null;
  /** It says where a Leading Model goes. */
  takes_path?: boolean;
  /** The Faction Indicator an `ability_input` Deploys a Unit from Reserves at. */
  indicator?: number | null;
  /** The engine's listing it opened from: what may discount and pay it, and its options. */
  listed?: AbilityOption;
}

export interface Draft extends Opening {
  aim: Aim;
  targets: Target[];
  /** Which way each of `targets` is turned, beside it; only a token ability sends them. */
  facings: number[];
  /** How many of `targets` are set, by a check: only the ones after are moved or turned. */
  points_locked: number;
  payment: number[];
  discounts: Discount[];
  option: number;
  path: DraftPath | null;
}

export type Edit =
  | { aim: Aim }
  /** `replaces`: in the last target's place, turned as it was. */
  | { target: Target; facing?: number; replaces?: boolean }
  | { facings: number[] }
  | { lock: true }
  | { pay: number }
  | { discount: Discount }
  | { option: number }
  | { path: DraftPath | null }
  | { unit: number };

/** What an ability is aimed at with what is named so far: its targets first, then its path. */
export function restingAim({ target_kind, takes_path }: Opening, targets: Target[] = []): Aim {
  if (targets.length > 0 && takes_path) return "path";
  return target_kind ?? (takes_path ? "path" : "none");
}

/** Everything it is aimed at is named: what it costs may now be paid. */
export function aimed({ ability, aim, target_kind, takes_path, targets, path }: Draft): boolean {
  if (takes_path && path === null) return false;
  // A wall is paid for after the last one is set, not after the first tap.
  if (ability in token_abilities && aim === "point") return false;
  return target_kind == null || targets.length > 0;
}

export function draftOf(opening: Opening): Draft {
  return {
    ...opening,
    aim: restingAim(opening),
    targets: [],
    facings: [],
    points_locked: 0,
    payment: [],
    discounts: [],
    option: 0,
    path: null,
  };
}

/**
 * The path as the board previews it, by the ability's own rule. The Unit that moves is a target in
 * Reserves if one is named, else the one acting.
 */
export function moverOf(view: GameView, { unit, targets }: Draft): number | null {
  const arriving = targets.flatMap((target) => {
    if (!("unit" in target)) return [];
    const named = byId(view.units, target.unit);
    return named !== undefined && named.models.length === 0 ? [named.id] : [];
  });
  return arriving[0] ?? unit;
}

/** Who stands on the Move stage for an ability's path, and how it is judged. */
export interface PathMover {
  /** `Move.unit`: the Unit that acts or is moved. */
  unit: number;
  /** The ability whose rule judges the path; null for an own Move or a Deploy. */
  ability: AbilityId | null;
  /** The Unit comes in from Reserves by this way. */
  deploy: Deploying | null;
  /**
   * The Models that arrive, held by the board under `unit`'s id; null where `unit`'s own Models
   * are the ones placed.
   */
  standIn: Unit | null;
}

/** The Unit an ability moves or arrives as, and what judges it; null while none is known. */
export function pathMover(view: GameView, content: ContentData, draft: Draft): PathMover | null {
  const { ability, unit } = draft;
  const acting = unit === null ? undefined : byId(view.units, unit);
  const base = (profile: UnitProfileId) => {
    const found = content.units.find((other) => other.id === profile);
    return found === undefined ? null : baseOfProfile(found);
  };
  if (draft.indicator != null) return indicatorMover(view, draft, base);
  if (draft.mode === "input") return answerMover(view, draft);
  if (acting === undefined) return null;
  const arrives = draft.listed?.arrives ?? null;
  const arriving = arrives === null ? null : base(arrives.profile);
  if (arrives !== null && arriving !== null) {
    const standIn = standInOf({ ...acting, model_count_starting: arrives.models }, arriving);
    return { unit: acting.id, ability, deploy: null, standIn };
  }
  const mover = moverOf(view, draft);
  const moves = mover === null ? undefined : byId(view.units, mover);
  // A Unit in Reserves with no Models: Confirm judges it.
  return moves === undefined || moves.models.length === 0
    ? null
    : { unit: moves.id, ability, deploy: null, standIn: null };
}

/** A Unit in Reserves Deploys at a Faction Indicator, once it is named. */
function indicatorMover(
  view: GameView,
  draft: Draft,
  base: (profile: UnitProfileId) => Base | null,
): PathMover | null {
  const reserve = moverOf(view, draft);
  const named = reserve === null ? undefined : byId(view.units, reserve);
  const shape = named === undefined ? null : base(named.profile);
  if (named === undefined || shape === null || draft.indicator == null) return null;
  const via = { faction_indicator: { token: draft.indicator } };
  return {
    unit: named.id,
    ability: null,
    deploy: { via, from: null },
    standIn: standInOf(named, shape),
  };
}

/** The engine's `surprisedNova`: the Decoy's own Nova on the battlefield, else the first. */
export function surprisedNova(view: GameView, hologram: number): Unit | undefined {
  const decoy = byId(view.units, hologram);
  const novas = view.units.filter(
    (other) =>
      other.owner === decoy?.owner &&
      other.models.length > 0 &&
      (other.profile === "nova_stealth" || other.profile === "nova_assault"),
  );
  return novas.find((other) => other.id === decoy?.summoned_by) ?? novas[0];
}

/** The answers that set a Unit: a Decoy, Nova's Surprise!, a Deep Tunnel or a Shade. */
function answerMover(view: GameView, draft: Draft): PathMover | null {
  const { ability, unit } = draft;
  if (unit === null) return null;
  if (ability === "holo_decoy") {
    // The engine's `newestSummoned`: the Decoy the Nova just made.
    const decoy = view.units
      .filter((other) => other.profile === "holo_decoy" && other.summoned_by === unit)
      .filter((other) => other.models.length > 0)
      .at(-1);
    return decoy === undefined
      ? null
      : { unit: decoy.id, ability: null, deploy: null, standIn: null };
  }
  if (ability === "surprise") {
    const nova = surprisedNova(view, unit);
    const standIn = nova === undefined ? null : { ...nova, id: unit };
    return { unit, ability, deploy: null, standIn };
  }
  return { unit, ability, deploy: null, standIn: null };
}

const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);

// One card and one Model at most, and a card that discounts does not also pay (R-104).
function discounted(draft: Draft, named: Discount): Draft {
  const kept = draft.discounts.filter((other) => !same(other, named));
  if (kept.length < draft.discounts.length) return { ...draft, discounts: kept };
  const others = kept.filter((other) => "card" in other !== "card" in named);
  const payment = draft.payment.filter((card) => !("card" in named && named.card === card));
  return { ...draft, payment, discounts: [...others, named] };
}

/** A target or card named twice is taken back. */
export function edit(draft: Draft, change: Edit): Draft {
  if ("lock" in change) return { ...draft, points_locked: draft.targets.length };
  if ("discount" in change) return discounted(draft, change.discount);
  if ("target" in change) {
    const named = draft.targets.map((target, at) => ({ target, facing: draft.facings[at] ?? 0 }));
    const split = (list: typeof named) => {
      const targets = list.map((one) => one.target);
      const facings = list.map((one) => one.facing);
      return { ...draft, targets, facings, aim: restingAim(draft, targets) };
    };
    if (change.replaces) {
      const facing = named.at(-1)?.facing ?? 0;
      return split([...named.slice(0, -1), { target: change.target, facing }]);
    }
    let kept = named.filter((other) => !same(other.target, change.target));
    if (kept.length < named.length) {
      return split(kept);
    }
    // An ability that takes a table edge takes one, as a Deploy at an indicator takes one Unit.
    if ("edge" in change.target) kept = kept.filter((other) => !("edge" in other.target));
    if (draft.indicator != null && "unit" in change.target) kept = [];
    if (kept.length >= targets_max) return draft;
    return split([...kept, { target: change.target, facing: change.facing ?? 0 }]);
  }
  // A path named anew (a tap, a drag) keeps the way the player turned the Unit.
  if ("path" in change) {
    const kept = { facing: draft.path?.facing, towards: draft.path?.towards };
    const path = change.path === null ? null : { ...kept, ...change.path };
    return { ...draft, path };
  }
  if ("pay" in change) {
    const kept = draft.payment.filter((card) => card !== change.pay);
    const payment = kept.length < draft.payment.length ? kept : [...kept, change.pay];
    const discounts = draft.discounts.filter(
      (other) => !("card" in other && other.card === change.pay),
    );
    return { ...draft, payment, discounts };
  }
  return { ...draft, ...change };
}

export function stagedOf(draft: Draft): Staged | null {
  const { mode, unit, owner, ability, targets, payment, discounts, option } = draft;
  const path =
    draft.path === null
      ? null
      : {
          ...draft.path,
          waypoints: [],
          followers: [],
          facing: draft.path.facing ?? null,
          follower_facings: [],
          towards: draft.path.towards ?? null,
        };
  if (mode === "input") return { kind: "ability_input", targets, path };
  if (unit === null) return null;
  const priced = { unit, ability, targets, payment, discounts };
  if (mode === "react") return { kind: "react", ...priced };
  const facings = ability in token_abilities ? draft.facings.slice(0, targets.length) : [];
  return { kind: "use_ability", ...priced, owner, option, path, facings };
}
