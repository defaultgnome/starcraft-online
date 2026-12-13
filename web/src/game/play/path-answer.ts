// What the engine says of a path: the move it judges, the preview line, and the followers to send.
import { byId } from "../../data/ids";
import type { Move, MoveKind, Point } from "../../gen/engine";
import { previewOf as askPreview } from "../board/board-queries";
import type { BoardModel } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { action_labels, hand_words, problem_words } from "./action-words";
import type { PathPick, PathPickOptions } from "./path-stage";
import type { PathKind, Staged } from "./staged";

export type PathStaged = Extract<Staged, { kind: PathKind | "charge_move" }>;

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

const move_kinds: Record<PathPick["kind"], MoveKind> = {
  move: "move",
  run: "run",
  disengage: "disengage",
  charge_move: "charge",
};

/** The move the engine judges for the pick's Leading Model going to `to`. */
export function moveOf(
  { unit, kind, leader, distance, targets, facing }: PathPick,
  to: Point,
): Move {
  const charge_targets = targets ?? [];
  const waypoints = null;
  const ability = null;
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
export function previewOf(staged: PathStaged, board: BoardModel, blind: boolean): Preview {
  const answer = board.preview();
  const not_ready = { ready: false, lost: [] };
  if (answer.kind === "failed") return { ...not_ready, lines: [answer.message] };
  if (answer.kind === "waiting") return { ...not_ready, lines: [] };
  const { move, check, lost, hand_problem, reach } = answer.value;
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
    return { lines: [...lines, problem_words[check.problem]], ready: blind, lost: [], bad: true };
  }
  if (hand_problem !== null) {
    // Still sendable: the player may accept the removal instead of placing again.
    return { lines: [...lines, hand_words[hand_problem]], ready: true, lost, bad: true };
  }
  return { lines, ready: true, lost };
}

/** The staged path as sent: with the Models placed by hand, once the engine takes them all. */
export function withFollowers(
  options: PathPickOptions,
  pick: PathPick | null,
  staged: PathStaged,
): PathStaged {
  if (pick === null || pick.placed.length === 0) return staged;
  const answer = options.board.preview();
  // The board's answer, unless it is not about this end and placement yet (read before flush).
  const fresh =
    answer.kind === "ok" &&
    sameEnd(answer.value.move, staged) &&
    answer.value.placed === pick.placed;
  const current = fresh
    ? answer
    : askPreview(options.engine(), options.view(), moveOf(pick, staged.to), pick.placed);
  if (current.kind !== "ok" || current.value.manual.length === 0) return staged;
  const { manual, manual_facings } = current.value;
  // Facings go only where the player turned a Model by hand; else they follow the leader.
  if (!pick.hands.some((hand) => hand.facing !== undefined)) {
    return { ...staged, followers: manual };
  }
  return { ...staged, followers: manual, follower_facings: manual_facings };
}

function sameEnd(move: Move, { unit, leader, to }: PathStaged): boolean {
  return move.unit === unit && move.leader === leader && move.to.x === to.x && move.to.y === to.y;
}
