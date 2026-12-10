// An ability being aimed: what it is aimed at and paid with, and the Staged Action that makes.
import type {
  AbilityId,
  AbilityOwner,
  DecisionInputKind,
  Discount,
  Point,
  Target,
} from "../../gen/engine";
import type { Staged } from "./staged";

/** Soft limit: targets one command may name (engine `command_targets_max`). */
export const targets_max = 8;

/**
 * What the next tap or chip names. `path` is where the Leading Model goes; `consume` is the
 * Model removed to lower the cost.
 */
export type Aim = "unit" | "model" | "point" | "marker" | "card" | "edge" | "path" | "consume";

export interface Opening {
  mode: "use" | "react" | "input";
  /** The acting Unit; null where it is not known, or not yet named. */
  unit: number | null;
  owner: AbilityOwner;
  ability: AbilityId;
  /** What an `ability_input` asks for. */
  wants?: DecisionInputKind;
  /** The cards the engine listed as able to discount a use, from the listing it opened from. */
  discountCards?: number[];
}

export interface Draft extends Opening {
  aim: Aim;
  targets: Target[];
  payment: number[];
  discounts: Discount[];
  option: number;
  path: { leader: number; to: Point } | null;
}

export type Edit =
  | { aim: Aim }
  | { target: Target }
  | { pay: number }
  | { discount: Discount }
  | { option: number }
  | { path: { leader: number; to: Point } | null }
  | { unit: number };

export function draftOf(opening: Opening): Draft {
  const aim: Aim = opening.wants === "path" ? "path" : "unit";
  return { ...opening, aim, targets: [], payment: [], discounts: [], option: 0, path: null };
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
    let kept = draft.targets.filter((other) => !same(other, change.target));
    if (kept.length < draft.targets.length) return { ...draft, targets: kept };
    // An ability that takes a table edge takes one.
    if ("edge" in change.target) kept = kept.filter((other) => !("edge" in other));
    if (kept.length >= targets_max) return draft;
    return { ...draft, targets: [...kept, change.target] };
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
      : { ...draft.path, waypoints: [], followers: [], facing: null, follower_facings: [] };
  if (mode === "input") return { kind: "ability_input", targets, path };
  if (unit === null) return null;
  const priced = { unit, ability, targets, payment, discounts };
  if (mode === "react") return { kind: "react", ...priced };
  return { kind: "use_ability", ...priced, owner, option, path };
}
