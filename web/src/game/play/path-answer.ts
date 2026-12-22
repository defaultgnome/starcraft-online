// What the engine says of a path: the move it judges, the preview line, and the followers to send.
import { byId } from "../../data/ids";
import type { FollowersCheckProblem, Move, MoveKind, Point } from "../../gen/engine";
import { counted } from "../../ui/values";
import { previewOf as askPreview } from "../board/board-queries";
import type { BoardModel } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { action_labels, hand_words, handRefusal, problem_words } from "./action-words";
import { type PathPick, type PathPickOptions, spotted } from "./path-stage";
import type { PathKind, Staged } from "./staged";

const move_kinds: Record<PathPick["kind"], MoveKind> = {
  move: "move",
  run: "run",
  disengage: "disengage",
  charge_move: "charge",
  close_ranks: "close_ranks",
};

export type PathStaged = Extract<Staged, { kind: PathKind | "charge_move" }>;

/** A path as previewed: a Close Ranks' too, which is sent only as part of its attack. */
export type PathPreviewed = PathStaged | Extract<Staged, { kind: "close_ranks" }>;

/** What carries a path's Followers: a staged path or Deploy, or an ability's own path. */
interface Pathed {
  unit: number;
  leader: number;
  to: Point;
  followers?: Point[];
  follower_facings?: number[];
}

export interface Preview {
  lines: string[];
  /** The Staged Action can be sent, as far as this screen knows. */
  ready: boolean;
  /** Models the Action would remove. */
  lost: number[];
  /** A Disengage that fails (R-063). */
  failed?: boolean;
  /** The Action is refused or its placement was: drawn red at the ghost. */
  bad?: true;
  /** The Unit whose Models go, where it is not the selected one (an ability's move). */
  mover?: number;
}

/** The move the engine judges for the pick's Leading Model going to `to`. */
export function moveOf(pick: PathPick, to: Point): Move {
  const { unit, kind, leader, distance, targets, facing } = pick;
  const charge_targets = targets ?? [];
  const waypoints = null;
  const { ability } = pick;
  const rest = { waypoints, distance, charge_targets, ability, facing };
  return { kind: move_kinds[kind], unit, leader, to, ...rest };
}

// Staying where it stands, as a Disengage that fails: when the engine says it would (R-063).
export function stuckAt(options: PathPickOptions, unit: number, leader: number): Point | null {
  const engine = options.engine();
  const view = options.view();
  const at = byId(view.units, unit)?.models[leader]?.position;
  if (engine === null || at === undefined) return null;
  const stay: Move = {
    kind: "disengage",
    unit,
    leader,
    to: at,
    waypoints: null,
    distance: null,
    charge_targets: [],
    ability: null,
    facing: null,
  };
  const check = engine.checkMove(view, stay);
  return "ok" in check && check.ok.problem === "disengage_fails" ? at : null;
}

// `blind`: a Charge move whose declaration was not heard, so only the engine can refuse it.
export function previewOf(staged: PathPreviewed, board: BoardModel, blind: boolean): Preview {
  const answer = board.preview();
  const not_ready = { ready: false, lost: [] };
  if (answer.kind === "failed") return { ...not_ready, lines: [answer.message] };
  if (answer.kind === "waiting") return { ...not_ready, lines: [] };
  const { move, check, held, lost, hand_problem, reach } = answer.value;
  // An answer about an earlier drag frame says nothing of this one.
  if (!sameEnd(move, staged)) return { ...not_ready, lines: [] };
  if (check.problem === "disengage_fails") {
    const lines = [problem_words.disengage_fails];
    return { lines, ready: true, lost: [staged.leader], failed: true, bad: true };
  }
  const label = staged.kind === "charge_move" ? action_labels.charge : action_labels[staged.kind];
  const of = reach === null ? "" : ` / ${inchLabel(reach)}`;
  const lines = [`${label} ${inchLabel(check.length)}${of}`];
  if (check.problem !== null) {
    return {
      lines: [...lines, problem_words[check.problem]],
      ready: blind && !held,
      lost: [],
      bad: true,
    };
  }
  if (staged.kind !== "charge_move") return followersPreview(lines, lost, hand_problem);
  if (hand_problem === "charge_priority") {
    // Confirm refuses it: the hands must move closer (R-218).
    return { lines: [...lines, hand_words[hand_problem]], ready: false, lost: [], bad: true };
  }
  if (hand_problem !== null) {
    // Still sendable: the player may accept the removal instead of placing again.
    return { lines: [...lines, hand_words[hand_problem]], ready: true, lost, bad: true };
  }
  return { lines, ready: true, lost };
}

// Move, Run, Disengage (#79): an illegal end refuses the move; Models out of Coherency die.
function followersPreview(
  lines: string[],
  lost: number[],
  problem: FollowersCheckProblem | null,
): Preview {
  if (problem !== null) {
    const why = handRefusal(problem);
    return { lines: [...lines, why], ready: false, lost: [], bad: true };
  }
  if (lost.length === 0) return { lines, ready: true, lost };
  const out = `${counted(lost.length, "Model")} out of Coherency.`;
  return { lines: [...lines, out], ready: true, lost, bad: true };
}

/** The staged path as sent: with the Models placed by hand, once the engine takes them all. */
export function withFollowers<S extends Pathed>(
  options: PathPickOptions,
  pick: PathPick | null,
  staged: S,
): S {
  if (pick === null || pick.placed.length === 0) return staged;
  // A Charge's and a Deploy's Followers are the engine's to place, hands over its spots.
  if (pick.kind !== "charge_move" && !spotted(pick)) {
    return allFollowers(options, pick, staged);
  }
  const answer = options.board.preview();
  // The board's answer, unless it is not about this end and placement yet (read before flush).
  const fresh =
    answer.kind === "ok" &&
    sameEnd(answer.value.move, staged) &&
    answer.value.placed === pick.placed;
  const current = fresh
    ? answer
    : askPreview(
        options.engine(),
        options.view(),
        moveOf(pick, staged.to),
        pick.placed,
        pick.deploy,
      );
  if (current.kind !== "ok" || current.value.manual.length === 0) return staged;
  const { manual, manual_facings } = current.value;
  // Facings go only where the player turned a Model by hand; else they follow the leader.
  if (!pick.hands.some((hand) => hand.facing !== undefined)) {
    return { ...staged, followers: manual };
  }
  return { ...staged, followers: manual, follower_facings: manual_facings };
}

// Every Follower is where the player has it, placed or still standing: all are sent.
function allFollowers<S extends Pathed>(options: PathPickOptions, pick: PathPick, staged: S): S {
  const placed = [...pick.placed].sort((a, b) => a.model - b.model);
  const followers = placed.map((hand) => hand.at);
  // Facings go only where the player turned a Model by hand; else they follow the leader.
  if (!placed.some((hand) => hand.facing !== undefined)) return { ...staged, followers } as S;
  const unit = options.board.unitOf(pick.unit);
  const facing = pick.facing ?? unit?.models[pick.leader]?.facing ?? 0;
  const follower_facings = placed.map((hand) => hand.facing ?? facing);
  return { ...staged, followers, follower_facings } as S;
}

function sameEnd(
  move: Move,
  { unit, leader, to }: Pick<Pathed, "unit" | "leader" | "to">,
): boolean {
  return move.unit === unit && move.leader === leader && move.to.x === to.x && move.to.y === to.y;
}
