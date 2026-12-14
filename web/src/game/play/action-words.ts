// The words of an Activation: the Actions' names, and why a path cannot be taken.
import type { ActionKind, FollowersCheckProblem, MoveCheckProblem } from "../../gen/engine";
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
  not_previewed: "Checked when you Confirm.",
  disengage_fails: "Disengage fails: there is no way out.",
  in_reserves: "Checked when you Confirm.",
};

/** Where an ability's path says otherwise than a Move of the Unit's Speed. */
export const ability_problem_words: Partial<Record<MoveCheckProblem, string>> = {
  too_far: "That is further than the ability allows.",
  no_way: "There is no way there within the ability's reach.",
};

/** Why a trailing Model cannot be put where the player dropped it (R-081). */
export const hand_words: Record<FollowersCheckProblem, string> = {
  end_illegal: "A Model cannot end there.",
  not_in_coherency: "The Unit would not be In Coherency there.",
};

export const handRefusal = (problem: FollowersCheckProblem) =>
  `${hand_words[problem]} Move it or use Auto coherency.`;

export function isPath(kind: string): kind is PathKind {
  return kind === "move" || kind === "run" || kind === "disengage";
}

/** Whether the screen can play the Action yet. */
export function isBuilt(kind: ActionKind): kind is Exclude<ActionKind, "close_ranks"> {
  return kind !== "close_ranks";
}
