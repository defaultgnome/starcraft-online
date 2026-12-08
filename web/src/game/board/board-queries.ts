// The board's engine questions, over plain values.
import { type Answer, answerOf } from "../../engine/answer";
import type { Engine } from "../../engine/engine";
import type { GameView, Measure, Move, MoveCheck, Reach, Shading, Spot } from "../../gen/engine";
import { deployedUnits } from "./battlefield";

export interface MovePreview {
  move: Move;
  check: MoveCheck;
  /** Empty unless `check.problem` is null. */
  followers: Spot[];
  /** Models with no place (`at === null`): removed if this move is confirmed (C7). */
  lost: number[];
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
): Answer<MovePreview> {
  if (engine === null || move === null) return waiting;
  const check = answerOf(engine.checkMove(view, move));
  if (check.kind !== "ok") return check;
  const value: MovePreview = { move, check: check.value, followers: [], lost: [] };
  if (check.value.problem !== null) return { kind: "ok", value };
  const spots = answerOf(engine.placeFollowers(view, move));
  if (spots.kind !== "ok") return spots;
  const lost = spots.value.filter((spot) => spot.at === null).map((spot) => spot.model);
  return { kind: "ok", value: { ...value, followers: spots.value, lost } };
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
