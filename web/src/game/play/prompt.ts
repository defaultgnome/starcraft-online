// The words of the decisions answered without the board: the question and its options.
import { profileName } from "../unit-name";
import { ownerName, textOf } from "./ability-info";
import type { ContentData } from "../../gen/data";
import type {
  Decision,
  DecisionChoice,
  DecisionDraftPick,
  DraftKind,
  GameView,
  PlayerColour,
} from "../../gen/engine";

/** A Colour Choice's options are the backing ints of `PlayerColour` (data/player_colour.zig). */
export const colour_options: readonly PlayerColour[] = ["red", "blue"];

export interface PromptOption {
  label: string;
  detail: string | null;
}

const colour_labels: Record<PlayerColour, string> = { red: "Red", blue: "Blue" };

const draft_titles: Record<DraftKind, string> = {
  generic: "Pick a card",
  remove_mission: "Remove a Mission Card",
  pick_mission: "Pick the Mission",
  remove_deployment: "Remove a Deployment Card",
  pick_deployment: "Pick the Deployment",
};

export function promptTitle(decision: Decision, content: ContentData, view: GameView): string {
  if ("draft_pick" in decision) return draft_titles[decision.draft_pick.kind];
  if ("reaction_window" in decision) return "Your opponent's action allows a reaction";
  if (!("choice" in decision)) return "";
  const { kind, unit, marker } = decision.choice;
  switch (kind) {
    case "colour":
      return "Choose your Colour";
    case "draft_control":
      return "Choose which Draft you control";
    case "first_player_marker":
      return "Give the First Player Marker";
    case "first_activation":
      return "Choose who activates first";
    case "effect_order":
      return "Choose which effect resolves next";
    case "claim_marker":
      // Index 0 is Mission Marker 1.
      return `Claim Mission Marker ${(marker ?? 0) + 1} with ${unitName(content, view, unit)}?`;
    case "generic":
      return "Make a choice";
  }
}

/** One entry per option of a Choice or draft pick, in option order; else none. */
export function optionsOf(
  decision: Decision,
  names: [string, string],
  content: ContentData,
  view: GameView,
): PromptOption[] {
  if ("choice" in decision) return choiceOptions(decision.choice, names, content, view);
  if ("draft_pick" in decision) return cardOptions(decision.draft_pick, content);
  return [];
}

export function unitName(content: ContentData, view: GameView, unit: number | null): string {
  const profile = view.units.find((other) => other.id === unit)?.profile;
  return profile === undefined ? "a Unit" : profileName(content, profile);
}

function choiceOptions(
  choice: DecisionChoice,
  names: [string, string],
  content: ContentData,
  view: GameView,
): PromptOption[] {
  const worded = (labels: readonly string[]) => labels.map((label) => ({ label, detail: null }));
  switch (choice.kind) {
    case "colour":
      return worded(colour_options.map((colour) => colour_labels[colour]));
    case "draft_control":
      return worded(["Mission Draft", "Deployment Draft"]);
    case "first_player_marker":
    case "first_activation":
      return worded(names);
    case "claim_marker":
      return worded(["Claim", "Do not claim"]);
    case "effect_order":
      return worded(
        choice.effects.map(({ owner, ability }) => {
          const name = textOf(content, view, choice.player, owner, ability)?.name ?? ability;
          return `${name} (${ownerName(content, view, choice.player, owner)})`;
        }),
      );
    // The view does not say what these options are.
    case "generic":
      return worded(Array.from({ length: choice.option_count }, (_, at) => `Option ${at + 1}`));
  }
}

/** An option is a card id's backing int: the card's index in its table. */
function cardOptions(pick: DecisionDraftPick, content: ContentData): PromptOption[] {
  const missions = pick.kind === "remove_mission" || pick.kind === "pick_mission";
  return pick.options.map((card) => {
    if (missions) {
      const mission = content.mission_cards[card];
      if (mission === undefined) throw new Error(`No Mission Card ${card}.`);
      const detail = `${scale(mission.engagement_scale)}. ${mission.parameters_text}`;
      return { label: mission.name, detail };
    }
    const deployment = content.deployment_cards[card];
    if (deployment === undefined) throw new Error(`No Deployment Card ${card}.`);
    return { label: deployment.name, detail: scale(deployment.engagement_scale) };
  });
}

function scale(name: string): string {
  return name.charAt(0).toUpperCase() + name.slice(1).replaceAll("_", " ");
}
