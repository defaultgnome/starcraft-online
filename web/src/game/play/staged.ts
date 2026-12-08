// A Staged Action: what a player has picked but not Confirmed, and the Command it becomes.
import type { Command, Decision } from "../../gen/engine";

export type Staged =
  // `pass`: pass, end the Activation, or decline a reaction or input, by the decision.
  { kind: "pass" } | { kind: "choose"; option: number } | { kind: "draft_pick"; option: number };

/** The Command for a Staged Action under the decision on top; null when it does not answer it. */
export function commandOf(staged: Staged, decision: Decision): Command | null {
  switch (staged.kind) {
    case "pass":
      return passOf(decision);
    case "choose":
      if (!("choice" in decision) || staged.option >= decision.choice.option_count) return null;
      return { choose: { option: staged.option } };
    case "draft_pick":
      if (!("draft_pick" in decision)) return null;
      if (staged.option >= decision.draft_pick.option_count) return null;
      return { draft_pick: { option: staged.option } };
  }
}

/** C5: what is staged when a decision becomes yours. It is never sent without Confirm. */
export function defaultStaged(decision: Decision): Staged | null {
  if ("choice" in decision) return { kind: "choose", option: decision.choice.option_default };
  if ("reaction_window" in decision) return { kind: "pass" };
  return null;
}

function passOf(decision: Decision): Command | null {
  if ("activation" in decision) return { pass: {} };
  if ("unit_turn" in decision) return { end_activation: {} };
  if ("reaction_window" in decision) return { decline_reaction: {} };
  if ("ability_input" in decision) {
    return { ability_input: { targets: [], path: null, decline: true } };
  }
  return null;
}
