// The board's engine questions, over plain values.
import { type Answer, answerOf } from "../../engine/answer";
import type { Engine } from "../../engine/engine";
import type {
  FollowersCheckProblem,
  GameView,
  Measure,
  Move,
  MoveCheck,
  Point,
  Reach,
  Shading,
  Spot,
} from "../../gen/engine";
import { deployedUnits } from "./battlefield";

/** A Model the player put down by hand (R-001). */
export interface HandPlaced {
  model: number;
  at: Point;
  /** The way it ends facing (R-192); absent: the Leading Model's end facing. */
  facing?: number;
}

export interface MovePreview {
  move: Move;
  check: MoveCheck;
  /** Empty unless `check.problem` is null. */
  followers: Spot[];
  /** Models with no place (`at === null`): removed if this move is confirmed (C7). */
  lost: number[];
  /** Where every follower goes when the player placed the lost ones legally; else empty. */
  manual: Point[];
  /** The way each of `manual` faces, beside it. */
  manual_facings: number[];
  /** Why the engine refused the hand placement; null when none was refused. */
  hand_problem: FollowersCheckProblem | null;
  /** What the player put down, legal or not. */
  placed: HandPlaced[];
}

export interface Sight {
  observer: number;
  /** Per other deployed Unit: what the observer's Models see of it. */
  targets: { unit: number; seen: number[][] }[];
}

const waiting: Answer<never> = { kind: "waiting" };

export function shadingOf(
  engine: Engine | null,
  view: GameView,
  reach: Reach | null,
): Answer<Shading> {
  if (engine === null || reach === null) return waiting;
  return answerOf(engine.moveReach(view, reach));
}

export function previewOf(
  engine: Engine | null,
  view: GameView,
  move: Move | null,
  placed: HandPlaced[] = [],
): Answer<MovePreview> {
  if (engine === null || move === null) return waiting;
  const check = answerOf(engine.checkMove(view, move));
  if (check.kind !== "ok") return check;
  const value: MovePreview = {
    move,
    check: check.value,
    followers: [],
    lost: [],
    manual: [],
    manual_facings: [],
    hand_problem: null,
    placed,
  };
  if (check.value.problem !== null) return { kind: "ok", value };
  const spots = answerOf(engine.placeFollowers(view, move));
  if (spots.kind !== "ok") return spots;
  const lost = spots.value.filter((spot) => spot.at === null).map((spot) => spot.model);
  const automatic = { ...value, followers: spots.value, lost };
  // The engine takes hand placement only with a position for every lost Model (R-081).
  const covered = lost.length > 0 && lost.every((m) => placed.some((hand) => hand.model === m));
  if (!covered) return { kind: "ok", value: automatic };
  return handPlaced(engine, view, automatic);
}

// Every follower's position, the lost ones as placed, asked of the engine (R-081).
function handPlaced(engine: Engine, view: GameView, preview: MovePreview): Answer<MovePreview> {
  const followers = preview.followers.map((spot) => {
    const hand = preview.placed.find((each) => each.model === spot.model);
    return { ...spot, at: hand?.at ?? spot.at, facing: hand?.facing ?? spot.facing };
  });
  const manual = followers.flatMap((spot) => (spot.at === null ? [] : [spot.at]));
  const manual_facings = followers.flatMap((spot) => (spot.at === null ? [] : [spot.facing]));
  const check = answerOf(engine.checkFollowers(view, preview.move, manual, manual_facings));
  if (check.kind !== "ok") return check;
  if (check.value.problem !== null) {
    return { kind: "ok", value: { ...preview, hand_problem: check.value.problem } };
  }
  return { kind: "ok", value: { ...preview, followers, lost: [], manual, manual_facings } };
}

export function sightOf(
  engine: Engine | null,
  view: GameView,
  observer: number | null,
): Answer<Sight> {
  if (engine === null || observer === null) return waiting;
  const targets: Sight["targets"] = [];
  for (const unit of deployedUnits(view.units)) {
    if (unit.id === observer) continue;
    const seen = answerOf(engine.visibleModels(view, observer, unit.id));
    if (seen.kind !== "ok") return seen;
    targets.push({ unit: unit.id, seen: seen.value });
  }
  return { kind: "ok", value: { observer, targets } };
}

export function measureOf(
  engine: Engine | null,
  view: GameView,
  a: number,
  b: number,
): Answer<Measure> {
  if (engine === null) return waiting;
  return answerOf(engine.measure(view, a, b));
}
