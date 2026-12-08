// A Staged Action: what a player has picked but not Confirmed, and the Command it becomes.
import type { Command, Decision, Point } from "../../gen/engine";

/** The Actions that send a Leading Model somewhere. */
export type PathKind = "move" | "run" | "disengage";

export type Staged =
  // `pass`: pass, end the Activation, or decline a reaction or input, by the decision.
  | { kind: "pass" }
  | { kind: "choose"; option: number }
  | { kind: "draft_pick"; option: number }
  | { kind: "hold"; unit: number }
  | { kind: PathKind; unit: number; leader: number; to: Point }
  // `from` is null where the player has no Entry Edge to come over.
  | { kind: "deploy"; unit: number; leader: number; from: Point | null; to: Point };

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
    case "hold":
      return mayAct(decision, staged.unit) ? { hold: { unit: staged.unit } } : null;
    case "move":
    case "run":
    case "disengage":
      return mayAct(decision, staged.unit) ? pathOf(staged.kind, staged) : null;
    case "deploy":
      if (staged.from === null || !mayAct(decision, staged.unit)) return null;
      return pathOf(staged.kind, staged);
  }
}

/** C5: what is staged when a decision becomes yours. It is never sent without Confirm. */
export function defaultStaged(decision: Decision): Staged | null {
  if ("choice" in decision) return { kind: "choose", option: decision.choice.option_default };
  if ("reaction_window" in decision) return { kind: "pass" };
  return null;
}

function mayAct(decision: Decision, unit: number): boolean {
  if ("activation" in decision) return true;
  if (!("unit_turn" in decision)) return false;
  return decision.unit_turn.unit === unit && decision.unit_turn.stage === "before_action";
}

// No waypoints or followers: the engine takes the shortest way and places the rest (R-001).
function pathOf(
  kind: PathKind | "deploy",
  path: { unit: number; leader: number; to: Point; from?: Point | null },
): Command {
  const body = {
    unit: path.unit,
    to: path.to,
    waypoints: [],
    leader: path.leader,
    from: path.from ?? null,
    followers: [],
    via: { entry_edge: {} },
  };
  if (kind === "deploy") return { deploy: body };
  if (kind === "move") return { move: body };
  return kind === "run" ? { run: body } : { disengage: body };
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
