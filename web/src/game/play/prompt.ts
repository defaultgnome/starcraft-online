// The words of the decisions answered without the board: the question and its options.
import { seatOf } from "../board/board-palette";
import { nameWithStatus, profileName, unitName } from "../unit-name";
import { ownerName, textOf } from "./ability-info";
import type { ContentData, MissionCard } from "../../gen/data";
import { counted, SCALE_NAMES } from "../../ui/values";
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
  /** The Colour of the player the option stands for, or who brought its card. */
  colour: PlayerColour | null;
  /** The Mission Card a Mission draft option stands for. */
  mission: MissionCard | null;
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
  if ("choice" in decision) {
    const { kind, player } = decision.choice;
    if (kind === "effect_order") return effectOptions(content, view, player);
    if (kind === "generic" && view.choice_options?.length === decision.choice.option_count) {
      return abilityOptions(content, view, player);
    }
    return choiceOptions(decision.choice, names, view);
  }
  if ("draft_pick" in decision) return cardOptions(decision.draft_pick, content, view);
  return [];
}

function worded(label: string, colour: PlayerColour | null = null): PromptOption {
  return { label, detail: null, colour, mission: null };
}

function colourOf(view: GameView, seat: number): PlayerColour {
  return seatOf(view.players?.[seat]?.colour ?? null, seat);
}

function choiceOptions(
  choice: DecisionChoice,
  names: [string, string],
  view: GameView,
): PromptOption[] {
  const plain = (labels: readonly string[]) => labels.map((label) => worded(label));
  switch (choice.kind) {
    case "colour":
      return colour_options.map((colour) => worded(colour_labels[colour], colour));
    case "draft_control":
      return plain(["Mission Draft", "Deployment Draft"]);
    case "first_player_marker":
    case "first_activation":
      return names.map((name, seat) => worded(name, colourOf(view, seat)));
    case "claim_marker":
      return plain(["Claim", "Do not claim"]);
    // `effect_order` is named from the view (`effectOptions`), and `generic` too
    // (`abilityOptions`) once the view names it: an unnamed one still has to be answerable.
    case "effect_order":
    case "generic":
      return plain(Array.from({ length: choice.option_count }, (_, at) => `Option ${at + 1}`));
  }
}

/** Each round effect by its ability and the card or Unit it is on. */
function effectOptions(content: ContentData, view: GameView, seat: number): PromptOption[] {
  return view.effect_options.map(({ owner, ability }) => {
    const name = textOf(content, view, seat, owner, ability)?.name ?? ability;
    const on =
      "unit" in owner
        ? numberedName(content, view, owner.unit)
        : ownerName(content, view, seat, owner);
    return worded(`${name} (${on})`);
  });
}

/** A Unit's name, numbered among its player's Units of the same profile where there are more. */
function numberedName(content: ContentData, view: GameView, id: number): string {
  const unit = view.units.find((other) => other.id === id);
  if (unit === undefined) return unitName(content, view, id);
  const alike = view.units.filter(
    (other) => other.owner === unit.owner && other.profile === unit.profile,
  );
  if (alike.length < 2) return unitName(content, view, id);
  const name = `${profileName(content, unit.profile)} ${alike.indexOf(unit) + 1}`;
  return nameWithStatus(name, unit);
}

/** What each option of an ability's Choice does, as the engine tells its chooser. */
function abilityOptions(content: ContentData, view: GameView, seat: number): PromptOption[] {
  return view.choice_options.map((option) => {
    const label =
      "ready_card" in option
        ? `Ready ${ownerName(content, view, seat, { card: option.ready_card })}`
        : "stay" in option
          ? `Keep ${unitName(content, view, option.stay)} on the battlefield`
          : `Return ${unitName(content, view, option.return_to_reserves)} to Reserves`;
    return worded(label);
  });
}

/** An option is a card id's backing int: the card's index in its table. */
function cardOptions(
  pick: DecisionDraftPick,
  content: ContentData,
  view: GameView,
): PromptOption[] {
  const missions = pick.kind === "remove_mission" || pick.kind === "pick_mission";
  return pick.options.map((card, at) => {
    const owner = pick.owners[at];
    if (owner === undefined) throw new Error(`No owner of draft option ${at}.`);
    const colour = colourOf(view, owner);
    if (missions) {
      const mission = content.mission_cards[card];
      if (mission === undefined) throw new Error(`No Mission Card ${card}.`);
      return { label: mission.name, detail: missionNumbers(mission), colour, mission };
    }
    const deployment = content.deployment_cards[card];
    if (deployment === undefined) throw new Error(`No Deployment Card ${card}.`);
    const detail = SCALE_NAMES[deployment.engagement_scale];
    return { label: deployment.name, detail, colour, mission: null };
  });
}

function missionNumbers(card: MissionCard): string {
  const { game_length_rounds, starting_supply, supply_escalation } = card;
  return [
    counted(game_length_rounds, "round"),
    `Starting supply ${starting_supply}`,
    `+${supply_escalation} supply per round`,
  ].join("\n");
}

/** The Deployment Card a draft option stands for; Mission drafts and other decisions have none. */
export function draftCard(decision: Decision, content: ContentData, option: number) {
  if (!("draft_pick" in decision)) return null;
  const { kind, options } = decision.draft_pick;
  if (kind !== "remove_deployment" && kind !== "pick_deployment") return null;
  const card = options[option];
  return (card === undefined ? undefined : content.deployment_cards[card]?.id) ?? null;
}

/** The card to preview on the board: the hovered option, else the staged one. */
export function previewedCard(
  decision: Decision,
  content: ContentData,
  hovered: number | null,
  staged: number | null,
) {
  const at = hovered ?? staged;
  return at === null ? null : draftCard(decision, content, at);
}
