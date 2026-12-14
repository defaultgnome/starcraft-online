// An ability being aimed: what it is aimed at and paid with, and the Staged Action that makes.
import { byId } from "../../data/ids";
import type { HandPlaced } from "../../engine/engine";
import type {
  AbilityId,
  AbilityOption,
  AbilityOwner,
  Discount,
  GameView,
  Move,
  Point,
  Target,
  TokenKind,
} from "../../gen/engine";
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
  payment: number[];
  discounts: Discount[];
  option: number;
  path: DraftPath | null;
  /** The Followers put down by hand, or by Auto coherency, round that path's end. */
  placed: HandPlaced[];
}

export type Edit =
  | { aim: Aim }
  /** `replaces`: in the last target's place, turned as it was. */
  | { target: Target; facing?: number; replaces?: boolean }
  | { facings: number[] }
  | { pay: number }
  | { discount: Discount }
  | { option: number }
  | { path: DraftPath | null }
  | { placed: HandPlaced[] }
  | { unit: number };

/** What an ability is aimed at with what is named so far: its targets first, then its path. */
export function restingAim({ target_kind, takes_path }: Opening, targets: Target[] = []): Aim {
  if (targets.length > 0 && takes_path) return "path";
  return target_kind ?? (takes_path ? "path" : "none");
}

/** Everything it is aimed at is named: what it costs may now be paid. */
export function aimed({ target_kind, takes_path, targets, path }: Draft): boolean {
  if (takes_path && path === null) return false;
  return target_kind == null || targets.length > 0;
}

export function draftOf(opening: Opening): Draft {
  return {
    ...opening,
    aim: restingAim(opening),
    targets: [],
    facings: [],
    payment: [],
    discounts: [],
    option: 0,
    path: null,
    placed: [],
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

export function moveOf(view: GameView, draft: Draft): Move | null {
  const { path, mode, ability } = draft;
  const mover = moverOf(view, draft);
  // An input sets the Unit at a token or an indicator: the engine judges that on Confirm.
  if (path === null || mover === null || mode === "input") return null;
  const rest = { waypoints: null, distance: null, charge_targets: [], ability };
  const { leader, to } = path;
  return { kind: "move", unit: mover, leader, to, ...rest, facing: path.facing ?? null };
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
      // A pushed wall's start facing is the wall's own, by its place in the list: only the last
      // point may be taken back, or the facings would drift onto the wrong walls.
      const last = same(named.at(-1)?.target, change.target);
      if (draft.ability === "telekinetic_push" && !last) return draft;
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
    const path = change.path === null ? null : { facing: draft.path?.facing, ...change.path };
    // The hands are round an end: a new one, or a new Leading Model, starts over.
    // ponytail: keep them as offsets (as path-stage does) if players mind.
    const moved = path?.leader !== draft.path?.leader || !same(path?.to, draft.path?.to);
    return { ...draft, path, placed: moved ? [] : draft.placed };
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
        };
  if (mode === "input") return { kind: "ability_input", targets, path };
  if (unit === null) return null;
  const priced = { unit, ability, targets, payment, discounts };
  if (mode === "react") return { kind: "react", ...priced };
  const facings = ability in token_abilities ? draft.facings.slice(0, targets.length) : [];
  return { kind: "use_ability", ...priced, owner, option, path, facings };
}
