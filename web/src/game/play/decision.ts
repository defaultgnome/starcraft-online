// What the decision on top of the stack is: who answers it, and what to say of it.
import type { ContentData } from "../../gen/data";
import type { ChoiceKind, Decision, DraftKind, GameView } from "../../gen/engine";
import { unitName } from "./prompt";

const choice_waits: Record<ChoiceKind, string> = {
  generic: "make a choice",
  first_activation: "choose who activates first",
  first_player_marker: "give the First Player Marker",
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
