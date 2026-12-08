// The words of an Activation: the Actions' names, and why a path cannot be taken.
import type { ActionKind, MoveCheckProblem } from "../../gen/engine";
import type { PathKind } from "./staged";

export const action_labels: Record<ActionKind, string> = {
  deploy: "Deploy",
  move: "Move",
  disengage: "Disengage",
  hold: "Hold",
  run: "Run",
  ranged_attack: "Ranged Attack",
  charge: "Charge",
  close_ranks: "Close Ranks",
  close_combat_attack: "Close Combat Attack",
  sabotage: "Sabotage",
  gather: "Gather",
  ability: "Ability",
};

export const problem_words: Record<MoveCheckProblem, string> = {
  end_illegal: "The Model cannot end there.",
  no_way: "There is no way there.",
  blocked: "The way there is blocked.",
  too_far: "That is further than the Unit's Speed.",
  target_not_engaged: "That does not Engage every target.",
};

export function isPath(kind: ActionKind): kind is PathKind {
  return kind === "move" || kind === "run" || kind === "disengage";
}

/** Whether the screen can play the Action yet. */
export function isBuilt(kind: ActionKind): kind is Exclude<ActionKind, "ability" | "close_ranks"> {
  return kind !== "ability" && kind !== "close_ranks";
}
