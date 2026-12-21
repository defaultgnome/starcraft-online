// A Staged Action: what a player has picked but not Confirmed, and the Command it becomes.
import type {
  AbilityId,
  AbilityOwner,
  Command,
  CommandMissionActionKind,
  Decision,
  DeployVia,
  Discount,
  EventModelRef,
  LeaderPath,
  Point,
  Target,
} from "../../gen/engine";

/** The Actions that send a Leading Model somewhere. */
export type PathKind = "move" | "run" | "disengage";

/** What a move staged by hand adds: where trailing Models go, and which way everyone faces. */
interface Turned {
  followers?: Point[];
  facing?: number;
  follower_facings?: number[];
  /** Move, Run, Disengage: the player accepts losing the Models out of Coherency (#79). */
  remove_out_of_coherency?: boolean;
}

export type AttackKind = "ranged_attack" | "close_combat_attack";

interface StagedAttack {
  kind: AttackKind;
  unit: number;
  weapon: number;
  target: number;
  spotter: EventModelRef | null;
  uses: AbilityId | null;
  /** The targeting Reactions said no to; not sent. */
  declined?: AbilityId[];
  /** Blast Template weapons: the Model of the target the template is centred on. */
  target_model: number | null;
  /** Where the template was slid to on that Model's base; null: centred. */
  template_at: Point | null;
  /** Flamer Template weapons: the Models that attack with the template (R-207). */
  flamers?: number[];
  /** The Close Ranks made first (rules 8.8.1); null attacks from where the Unit stands. */
  close_ranks: LeaderPath | null;
}

interface StagedUse {
  kind: "use_ability";
  unit: number;
  owner: AbilityOwner;
  ability: AbilityId;
  targets: Target[];
  payment: number[];
  discounts: Discount[];
  option: number;
  path: LeaderPath | null;
  /** Which way each point target is turned, beside `targets`; absent sends none (R-195). */
  facings?: number[];
}

interface StagedDeploy {
  kind: "deploy";
  unit: number;
  leader: number;
  /** Null for a Unit set down (PLACE), and where there is no Entry Edge to come over. */
  from: Point | null;
  to: Point;
  facing?: number;
  /** The way, where it is not the player's own Entry Edge. */
  via?: DeployVia;
  /** Where the player put every Model after the Leading Model by hand; absent: the engine does. */
  followers?: Point[];
  follower_facings?: number[];
}

export type Staged =
  // `pass`: pass, end the Activation, or decline a reaction or input, by the decision.
  | { kind: "pass" }
  | { kind: "choose"; option: number }
  | { kind: "draft_pick"; option: number }
  | { kind: "hold"; unit: number }
  // `followers`: where the player put every trailing Model by hand; absent places them for us.
  // `facing`: the way the Leading Model ends; absent keeps its facing. `follower_facings` goes
  // with `followers` (R-192).
  | ({ kind: PathKind; unit: number; leader: number; to: Point } & Turned)
  | StagedDeploy
  | StagedAttack
  // The Leading Model's end of a Close Ranks: it goes into its attack, never sent alone.
  | { kind: "close_ranks"; unit: number; leader: number; to: Point; facing?: number }
  | { kind: "declare_charge"; unit: number; leader: number; targets: number[] }
  | ({ kind: "charge_move"; unit: number; leader: number; to: Point } & Turned)
  | { kind: "mission_action"; unit: number; marker: number; action: CommandMissionActionKind }
  // `next`: the Models that may go after `models`; while there is one, one more is owed.
  | { kind: "remove_casualties"; models: number[]; next?: number[] }
  | StagedUse
  | {
      kind: "react";
      unit: number;
      ability: AbilityId;
      targets: Target[];
      payment: number[];
      discounts: Discount[];
    }
  | { kind: "ability_input"; targets: Target[]; path: LeaderPath | null }
  // Where a token or Unit with DISPLACEMENT is set beside the Leading Model.
  | { kind: "displace"; at: Point };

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
    case "charge_move": {
      if (!("charge_move" in decision) || decision.charge_move.unit !== staged.unit) return null;
      const followers = staged.followers ?? [];
      return {
        charge_move: {
          to: staged.to,
          waypoints: [],
          followers,
          impact: [],
          facing: staged.facing ?? null,
          follower_facings: staged.follower_facings ?? [],
        },
      };
    }
    case "remove_casualties":
      if (!("casualties" in decision) || staged.next?.length) return null;
      if (staged.models.length > decision.casualties.removable_max) return null;
      return { remove_casualties: { models: staged.models } };
    case "use_ability":
      return useOf(staged, decision);
    case "react": {
      if (!("reaction_window" in decision)) return null;
      const { kind: _, ...body } = staged;
      return { react: body };
    }
    case "ability_input":
      return inputOf(staged, decision);
    case "close_ranks":
      return null;
    case "displace":
      return "displacement" in decision ? { displace: { to: staged.at } } : null;
    default:
      return actionOf(staged, decision);
  }
}

/** C5: what is staged when a decision becomes yours. It is never sent without Confirm. */
export function defaultStaged(decision: Decision): Staged | null {
  // A Colour is the player's own pick: none is pre-selected.
  if ("choice" in decision) {
    const { kind, option_default } = decision.choice;
    return kind === "colour" ? null : { kind: "choose", option: option_default };
  }
  if ("reaction_window" in decision) return { kind: "pass" };
  if ("casualties" in decision) {
    return { kind: "remove_casualties", models: decision.casualties.default };
  }
  return null;
}

/** Whether `staged` is what the decision started with, so nothing of the player's own is staged. */
export function isDefault(staged: Staged | null, start: Staged | null): boolean {
  // ponytail: JSON compare; Staged is plain data.
  return JSON.stringify(staged) === JSON.stringify(start);
}

type UnitAction = Extract<
  Staged,
  { kind: "hold" | PathKind | "deploy" | AttackKind | "declare_charge" | "mission_action" }
>;

// The Commands that open an Activation, or for a ranged attack add a batch to it.
function actionOf(staged: UnitAction, decision: Decision): Command | null {
  if (!mayAct(decision, staged.unit, staged.kind === "ranged_attack")) return null;
  switch (staged.kind) {
    case "hold":
      return { hold: { unit: staged.unit } };
    case "move":
    case "run":
    case "disengage":
      return pathOf(staged.kind, staged);
    case "deploy":
      // Without a start, only another way than the Entry Edge can bring a Unit in.
      return staged.from === null && !staged.via ? null : pathOf(staged.kind, staged);
    case "ranged_attack":
    case "close_combat_attack":
      return attackOf(staged);
    case "declare_charge": {
      const { unit, targets, leader } = staged;
      if (targets.length === 0) return null;
      return { declare_charge: { unit, targets, leader, nominated: [] } };
    }
    case "mission_action": {
      const { unit, marker, action } = staged;
      return { mission_action: { unit, marker, kind: action } };
    }
  }
}

/** Rules 10.2: an Active Ability is used as a Unit activates, or before or after its Action. */
export function mayUse(decision: Decision, unit: number): boolean {
  if ("activation" in decision) return true;
  if (!("unit_turn" in decision) || decision.unit_turn.unit !== unit) return false;
  return decision.unit_turn.stage !== "in_action";
}

function useOf(staged: StagedUse, decision: Decision): Command | null {
  if (!mayUse(decision, staged.unit)) return null;
  const { kind: _, ...body } = staged;
  return { use_ability: { facings: [], ...body } };
}

// The engine refuses an answer without what the Decision asks for, unless it declines.
function inputOf(
  { targets, path }: Extract<Staged, { kind: "ability_input" }>,
  decision: Decision,
): Command | null {
  if (!("ability_input" in decision)) return null;
  const { kind } = decision.ability_input;
  if (kind === "targets" && targets.length === 0) return null;
  if (kind === "path" && path === null) return null;
  return { ability_input: { targets, path, decline: false } };
}

function mayAct(decision: Decision, unit: number, batches: boolean): boolean {
  if ("activation" in decision) return true;
  if (!("unit_turn" in decision) || decision.unit_turn.unit !== unit) return false;
  const { stage } = decision.unit_turn;
  return stage === "before_action" || (batches && stage === "in_action");
}

function attackOf(staged: StagedAttack): Command {
  const { kind, unit, target, weapon, spotter, uses, target_model, template_at, flamers } = staged;
  const body = {
    unit,
    target,
    weapon,
    spotter,
    close_ranks: staged.close_ranks,
    targets: [],
    uses,
    target_model,
    template_at,
    flamers: flamers ?? [],
  };
  return kind === "ranged_attack" ? { ranged_attack: body } : { close_combat_attack: body };
}

// No waypoints: the engine takes the shortest way. Without hand-placed followers it places the
// rest (R-001).
function pathOf(
  kind: PathKind | "deploy",
  path: {
    unit: number;
    leader: number;
    to: Point;
    from?: Point | null;
    followers?: Point[];
    facing?: number;
    follower_facings?: number[];
    remove_out_of_coherency?: boolean;
    via?: DeployVia;
  },
): Command {
  const body = {
    unit: path.unit,
    to: path.to,
    waypoints: [],
    leader: path.leader,
    from: path.from ?? null,
    followers: path.followers ?? [],
    via: path.via ?? { entry_edge: {} },
    facing: path.facing ?? null,
    follower_facings: path.follower_facings ?? [],
    remove_out_of_coherency: path.remove_out_of_coherency ?? false,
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
