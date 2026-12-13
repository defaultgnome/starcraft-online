// The preview's pure logic: the editor state as the engine's battlefield, the engine's load
// faults as a message and a piece to select, and the two viewpoints of a line of sight.
import type { Answer } from "../../engine/answer";
import type {
  Battlefield,
  BattlefieldFault,
  BattlefieldProblem,
  LineOfSightInput,
  Viewpoint,
} from "../../gen/engine";
import { type EditorState, type PieceId, toMapFile } from "../editor/state";
import { grass_size } from "../limits";
import type { Point } from "../schema";

type LoadCheck = Answer<{ problems: readonly BattlefieldProblem[] }>;

export interface LoadFailure {
  /** The editor piece at fault; null when the sides or the piece count are. */
  piece: PieceId | null;
  message: string;
}

export interface Sight {
  a: Point;
  b: Point;
  /** Base radius in 1/100 inch; 1 is a point. */
  radius: number;
  size: number;
  flying: boolean;
}

const fault_messages: Record<BattlefieldFault, string> = {
  side_out_of_range: "A side of the battlefield is out of range.",
  too_many_terrain: "There are too many terrain pieces.",
  too_many_vertices: "A piece has too many corners.",
  coordinate_out_of_range: "A corner is too far from the battlefield.",
  not_convex: "A piece is not convex.",
  wrong_winding: "A piece has its corners in the wrong order.",
  too_many_access_points: "A piece has too many access points.",
  access_point_off_edge: "An access point is not on an edge of its piece.",
  unknown_parent: "A piece stands on one that does not exist.",
  stack_too_deep: "Pieces are stacked too deep.",
  effective_size_too_large: "A stack is too tall.",
  grass_size: `Grass must be size ${grass_size}.`,
};

/** What the engine loads: the file shape (stack indices, renumbered groups) without `art`. */
export function battlefieldFrom(state: EditorState): Battlefield {
  const { map } = toMapFile(state);
  return {
    width: map.width,
    height: map.height,
    terrain: map.terrain.map(({ art: _art, ...piece }) => piece),
  };
}

/** The engine names a piece by its index in the file; the editor selects by id. */
export function loadFailure(state: EditorState, problem: BattlefieldProblem): LoadFailure {
  const index = problem.piece;
  const piece = index === null ? undefined : state.pieces[index];
  const where = piece === undefined ? "" : ` (piece ${index})`;
  return { piece: piece?.id ?? null, message: fault_messages[problem.fault] + where };
}

/** The panel names the first problem; the problems list shows them all. */
export function firstFailure(state: EditorState, check: LoadCheck): LoadFailure | null {
  const problem = check.kind === "ok" ? check.value.problems[0] : undefined;
  return problem === undefined ? null : loadFailure(state, problem);
}

export function loadsCleanly(check: LoadCheck): boolean {
  return check.kind === "ok" && check.value.problems.length === 0;
}

export function lineOfSightInput(map: Battlefield, sight: Sight): LineOfSightInput {
  const viewpoint = (centre: Point): Viewpoint => ({
    circle: { centre, radius: sight.radius, half_spine: 0, facing: 0, cross: false },
    size: sight.size,
    flying: sight.flying,
    footing: null,
  });
  return { map, a: viewpoint(sight.a), b: viewpoint(sight.b) };
}

/** A viewpoint dragged to `world`: whole units, kept on the battlefield. */
export function clampToBattlefield(state: EditorState, world: Point): Point {
  const clamp = (value: number, side: number) => Math.min(Math.max(Math.round(value), 0), side);
  return { x: clamp(world.x, state.width), y: clamp(world.y, state.height) };
}

/** A new map may be smaller: keeps the viewpoints on the battlefield the engine sees. */
export function clampSight(state: EditorState, sight: Sight): Sight {
  return { ...sight, a: clampToBattlefield(state, sight.a), b: clampToBattlefield(state, sight.b) };
}

/** Where the two viewpoints start: a quarter in from each end, mid-height. */
export function sightStart(state: EditorState): Pick<Sight, "a" | "b"> {
  const y = Math.round(state.height / 2);
  return {
    a: { x: Math.round(state.width / 4), y },
    b: { x: Math.round((state.width * 3) / 4), y },
  };
}

/** The viewpoint within `reach` world units of `world`, nearest first; null when none. */
export function viewpointAt(sight: Sight, world: Point, reach: number): "a" | "b" | null {
  const distance = (p: Point) => Math.hypot(p.x - world.x, p.y - world.y);
  const [da, db] = [distance(sight.a), distance(sight.b)];
  if (Math.min(da, db) > reach) return null;
  return da <= db ? "a" : "b";
}
