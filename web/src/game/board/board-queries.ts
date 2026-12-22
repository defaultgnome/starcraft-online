// The board's engine questions, over plain values.
import { byId } from "../../data/ids";
import { type Answer, answerOf } from "../../engine/answer";
import type { Engine, HandPlaced } from "../../engine/engine";
import type {
  Base,
  FollowersCheck,
  DeployReach,
  Deploying,
  FollowersCheckProblem,
  GameView,
  Measure,
  Move,
  MoveCheck,
  Point,
  PointAim,
  Reach,
  Shading,
  Spot,
  Unit,
} from "../../gen/engine";

import { grownShading } from "./shading-mask";

export type { HandPlaced };

export interface MovePreview {
  move: Move;
  check: MoveCheck;
  /** `move.to` is illegal and the engine would snap it: it is held there under a drag. */
  held?: true;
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
  /** The Models a Charge's hand placement left short of a closer spot (R-218). */
  out_of_priority: number[];
  /** What the player put down, legal or not. */
  placed: HandPlaced[];
  /** The most the move may go (1/100 inch); null where the engine does not say. */
  reach: number | null;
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
  unitOf: (id: number) => Unit | undefined = (id) => byId(view.units, id),
): Answer<Shading> {
  if (engine === null || reach === null) return waiting;
  const answer = answerOf(engine.moveReach(view, reach));
  if (answer.kind !== "ok") return answer;
  // ponytail: with no leader named, model 0's Base widens every Model's reach; per-Model Bases
  // if a Unit ever mixes them.
  // A Unit set by an ability has the Base of the Unit it sets (`Shading.base`, else its stand-in).
  const model = unitOf(reach.unit)?.models[reach.leader ?? 0];
  if (model === undefined) return answer;
  const facing = reach.facing ?? model.facing;
  return { kind: "ok", value: grownShading(answer.value, answer.value.base ?? model.base, facing) };
}

/** Where the Leading Model of a Unit in Reserves may end its Deploy. */
export function deployShadingOf(
  engine: Engine | null,
  view: GameView,
  reach: DeployReach,
): Answer<Shading> {
  if (engine === null) return waiting;
  return answerOf(engine.deployReach(view, reach));
}

/** Where a Follower may be set after a legal move: what the board shades for it. */
export interface FollowerAim {
  move: Move;
  /** The move is a Deploy of a Unit in Reserves. */
  deploy?: Deploying;
  /** The Followers already put down, without `model`. */
  placed: HandPlaced[];
  model: number;
}

export function followerShadingOf(
  engine: Engine | null,
  view: GameView,
  { move, placed, model, deploy }: FollowerAim,
): Answer<Shading> {
  if (engine === null) return waiting;
  return answerOf(engine.followerReach(view, move, placed, model, deploy));
}

export function pointShadingOf(
  engine: Engine | null,
  view: GameView,
  aim: PointAim,
): Answer<Shading> {
  if (engine === null) return waiting;
  return answerOf(engine.pointTargets(view, aim));
}

/**
 * What the board draws where a body stands at each spot (a Follower, a token): the spots grown by
 * its `base`. Where `base` is null nothing lands there (a blast): the spots stand as they are.
 * Snapping keeps the raw spots.
 */
export function shownShading(
  answer: Answer<Shading>,
  base: Base | null,
  facing: number,
): Answer<Shading> {
  if (answer.kind !== "ok" || base === null) return answer;
  return { kind: "ok", value: grownShading(answer.value, base, facing) };
}

/**
 * The end a move is judged at (an illegal one snaps to the nearest legal), and if it holds. While
 * `held` under a drag, an end that may not be ended on (terrain) is not snapped (#89).
 */
export function judgedEnd(
  engine: Engine | null,
  view: GameView,
  move: Move,
  held = false,
  deploy: Deploying | null = null,
): { to: Point; legal: boolean } {
  if (engine === null) return { to: move.to, legal: true };
  const found = engine.previewMove(view, move, [], deploy ?? undefined);
  if ("failure" in found) return { to: move.to, legal: false };
  const { snapped } = found.ok;
  if (held && snapped) {
    const asked = engine.checkMove(view, move);
    if ("ok" in asked && asked.ok.problem === "end_illegal") return { to: move.to, legal: false };
  }
  return { to: snapped ?? move.to, legal: found.ok.check.problem === null };
}

export function previewOf(
  engine: Engine | null,
  view: GameView,
  move: Move | null,
  placed: HandPlaced[] = [],
  deploy: Deploying | null = null,
): Answer<MovePreview> {
  if (engine === null || move === null) return waiting;
  const answer = answerOf(engine.previewMove(view, move, placed, deploy ?? undefined));
  if (answer.kind !== "ok") return answer;
  const { spots, followers_check, reach, snapped } = answer.value;
  // A snapped answer judges another end: why `move.to` itself is refused is asked apart (#89).
  const asked = snapped ? answerOf(engine.checkMove(view, move)) : null;
  if (asked !== null && asked.kind !== "ok") return asked;
  const check = asked?.value ?? answer.value.check;
  const value: MovePreview = {
    move,
    check,
    ...(snapped ? { held: true as const } : {}),
    followers: [],
    lost: [],
    manual: [],
    manual_facings: [],
    hand_problem: null,
    out_of_priority: [],
    placed,
    reach,
  };
  if (check.problem !== null) return { kind: "ok", value };
  const lost = spots.filter((spot) => spot.at === null).map((spot) => spot.model);
  const automatic = { ...value, followers: spots, lost };
  // The engine checks the hand placement once it covers every lost Model (R-081).
  if (followers_check === null) return { kind: "ok", value: automatic };
  // A Charge's, a Deploy's and an ability's Followers are the engine's to place, hands over its
  // spots; in every other move they stand until moved.
  if (move.kind !== "charge" && move.ability === null && deploy === null) {
    return { kind: "ok", value: standing(value, spots, followers_check) };
  }
  if (followers_check.problem === "charge_priority") {
    // Legal places, in the wrong tier: the hands stay where put, and are drawn as refused.
    const { out_of_priority } = followers_check;
    return {
      kind: "ok",
      value: { ...handPlaced(automatic), hand_problem: "charge_priority", out_of_priority },
    };
  }
  if (followers_check.problem !== null) {
    return { kind: "ok", value: { ...automatic, hand_problem: followers_check.problem } };
  }
  return { kind: "ok", value: handPlaced(automatic) };
}

// Every follower where the player has it: the ones out of Coherency are lost on Confirm.
function standing(
  preview: MovePreview,
  spots: Spot[],
  { problem, out_of_coherency }: FollowersCheck,
): MovePreview {
  const followers = spots.map((spot) => {
    const hand = preview.placed.find((each) => each.model === spot.model);
    const in_coherency = !out_of_coherency.includes(spot.model);
    const facing = hand?.facing ?? spot.facing;
    return { ...spot, at: hand?.at ?? spot.at, facing, in_coherency };
  });
  const hand_problem = problem === "end_illegal" ? problem : null;
  // `manual` empty would draw the whole placement as refused.
  const manual = hand_problem === null ? followers.flatMap((f) => (f.at ? [f.at] : [])) : [];
  return { ...preview, followers, lost: out_of_coherency, manual, hand_problem };
}

// Every follower's position, the lost ones as placed: what the engine accepted (R-081).
function handPlaced(preview: MovePreview): MovePreview {
  const followers = preview.followers.map((spot) => {
    const hand = preview.placed.find((each) => each.model === spot.model);
    return { ...spot, at: hand?.at ?? spot.at, facing: hand?.facing ?? spot.facing };
  });
  const manual = followers.flatMap((spot) => (spot.at === null ? [] : [spot.at]));
  const manual_facings = followers.flatMap((spot) => (spot.at === null ? [] : [spot.facing]));
  return { ...preview, followers, lost: [], manual, manual_facings };
}

export function sightOf(
  engine: Engine | null,
  view: GameView,
  observer: number | null,
): Answer<Sight> {
  if (engine === null || observer === null) return waiting;
  const targets = answerOf(engine.visibleModelsAll(view, observer));
  if (targets.kind !== "ok") return targets;
  return { kind: "ok", value: { observer, targets: targets.value } };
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
