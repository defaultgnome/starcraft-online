// What the decision on top of the stack is: who answers it, and what to say of it.
import type { ContentData } from "../../gen/data";
import type { ChoiceKind, Decision, DraftKind, GameView } from "../../gen/engine";
import { unitName } from "../unit-name";
import { seatsLeftToRight } from "../view-model";

const choice_waits: Record<ChoiceKind, string> = {
  generic: "make a choice",
  first_activation: "choose who activates first",
  effect_order: "order the effects",
  colour: "choose a Colour",
  draft_control: "choose a Draft",
  claim_marker: "decide on a claim",
};

const draft_waits: Record<DraftKind, string> = {
  generic: "pick a card",
  remove_mission: "remove a Mission Card",
  pick_mission: "pick the Mission",
  remove_deployment: "remove a Deployment Card",
  pick_deployment: "pick the Deployment",
};

export function topDecision(view: GameView): Decision | null {
  return view.decisions.at(-1) ?? null;
}

export function deciderOf(decision: Decision): number {
  const [body] = Object.values(decision) as { player: number }[];
  if (body === undefined) throw new Error("A decision names nothing.");
  return body.player;
}

/** Whether a Unit's Action is asked for. */
export function asksAction(decision: Decision): boolean {
  return "activation" in decision || "unit_turn" in decision;
}

/** Whether the card asks a question, rather than waiting for something done on the board. */
export function asksQuestion(decision: Decision): boolean {
  return "choice" in decision || "draft_pick" in decision || "reaction_window" in decision;
}

/** Who activates first: each option is a player's, so it sits beside that player's column. */
export function asksBesideColumns(decision: Decision): boolean {
  return "choice" in decision && decision.choice.kind === "first_activation";
}

/** Which side of the board a seat's column is on, and so its option (option n is seat n). */
export function columnSide(seat: number, you: number | null | undefined): "left" | "right" {
  return seatsLeftToRight(you)[0] === seat ? "left" : "right";
}

/** What is asked of you, in a line for the turn pill. */
export function turnLine(decision: Decision, content: ContentData, view: GameView): string {
  if ("activation" in decision) return "Your activation: pick a Unit";
  if ("unit_turn" in decision) {
    return `Act with ${unitName(content, view, decision.unit_turn.unit)}`;
  }
  if ("charge_move" in decision) return "Drag your Leading Model, or tap where it goes";
  if ("ability_input" in decision) return "An ability asks for input";
  if ("casualties" in decision) return "Remove casualties";
  if ("displacement" in decision) {
    return "Tap where the pushed-aside token or Unit goes, touching your Leading Model";
  }
  return "Your decision";
}

/** What Pass does under this decision, or null where it does nothing. */
export function passLabel(decision: Decision): string | null {
  if ("activation" in decision) return "Pass";
  if ("unit_turn" in decision) return "End activation";
  if ("reaction_window" in decision || "ability_input" in decision) return "Decline";
  return null;
}

/** For the opponent and spectators: "Waiting for Mira: choose who activates first". */
export function decisionLine(
  decision: Decision,
  names: [string, string],
  content: ContentData,
  view: GameView,
): string {
  const name = names[deciderOf(decision) as 0 | 1];
  return `Waiting for ${name}: ${waitingFor(decision, content, view)}`;
}

function waitingFor(decision: Decision, content: ContentData, view: GameView): string {
  if ("choice" in decision) return choice_waits[decision.choice.kind];
  if ("draft_pick" in decision) return draft_waits[decision.draft_pick.kind];
  if ("activation" in decision) return "activate a Unit";
  if ("unit_turn" in decision) {
    return `act with ${unitName(content, view, decision.unit_turn.unit)}`;
  }
  if ("reaction_window" in decision) return "react";
  if ("charge_move" in decision) return "make the Charge move";
  if ("casualties" in decision) return "remove casualties";
  if ("displacement" in decision) return "set a pushed-aside token or Unit";
  return "answer an ability";
}
