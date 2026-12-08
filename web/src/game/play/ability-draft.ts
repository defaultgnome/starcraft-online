// An ability being aimed: what it is aimed at and paid with, and the Staged Action that makes.
import type { AbilityId, AbilityOwner, DecisionInputKind, Point, Target } from "../../gen/engine";
import type { Staged } from "./staged";

/** Soft limit: targets one command may name (engine `command_targets_max`). */
export const targets_max = 8;

/** What the next tap or chip names. `path` is where the Leading Model goes. */
export type Aim = "unit" | "model" | "point" | "marker" | "card" | "path";

export interface Opening {
  mode: "use" | "react" | "input";
  /** The acting Unit; null where it is not known, or not yet named. */
  unit: number | null;
  owner: AbilityOwner;
  ability: AbilityId;
  /** What an `ability_input` asks for. */
  wants?: DecisionInputKind;
}

export interface Draft extends Opening {
  aim: Aim;
  targets: Target[];
  payment: number[];
  option: number;
  path: { leader: number; to: Point } | null;
}

export type Edit =
  | { aim: Aim }
  | { target: Target }
  | { pay: number }
  | { option: number }
  | { path: { leader: number; to: Point } }
  | { unit: number };

export function draftOf(opening: Opening): Draft {
  const aim: Aim = opening.wants === "path" ? "path" : "unit";
  return { ...opening, aim, targets: [], payment: [], option: 0, path: null };
}

/** A target or card named twice is taken back. */
export function edit(draft: Draft, change: Edit): Draft {
  if ("target" in change) {
    const key = JSON.stringify(change.target);
    const kept = draft.targets.filter((other) => JSON.stringify(other) !== key);
    if (kept.length < draft.targets.length) return { ...draft, targets: kept };
    if (kept.length >= targets_max) return draft;
    return { ...draft, targets: [...kept, change.target] };
  }
  if ("pay" in change) {
    const kept = draft.payment.filter((card) => card !== change.pay);
    const payment = kept.length < draft.payment.length ? kept : [...kept, change.pay];
    return { ...draft, payment };
  }
  return { ...draft, ...change };
}

export function stagedOf(draft: Draft): Staged | null {
  const { mode, unit, owner, ability, targets, payment, option } = draft;
  const path = draft.path === null ? null : { ...draft.path, waypoints: [], followers: [] };
  if (mode === "input") return { kind: "ability_input", targets, path };
  if (unit === null) return null;
  if (mode === "react") return { kind: "react", unit, ability, targets, payment };
  return { kind: "use_ability", unit, owner, ability, targets, payment, option, path };
}
