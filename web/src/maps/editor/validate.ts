// The engine's load check (`engine/src/battlefield.zig`), reporting every problem rather than
// the first, plus the editor's own rule that pieces stay inside the battlefield.
import {
  access_point_count_max,
  battlefield_side_max,
  effective_size_max,
  footprint_vertex_count_max,
  grass_size,
  terrain_coordinate_abs_max,
  terrain_count_max,
  terrain_stack_depth_max,
} from "../limits";
import type { Point } from "../schema";
import { accessPointEdge } from "./access";
import { at } from "./assert";
import { hasPositiveWinding, isConvex } from "./geometry";
import { pieceIndex } from "./stack";
import type { EditorState, Piece, PieceId } from "./state";

export type BattlefieldError =
  | "SideOutOfRange"
  | "TooManyTerrain"
  | "TooManyVertices"
  | "CoordinateOutOfRange"
  | "NotConvex"
  | "WrongWinding"
  | "TooManyAccessPoints"
  | "AccessPointOffEdge"
  | "UnknownParent"
  | "StackTooDeep"
  | "EffectiveSizeTooLarge"
  | "GrassSize";

export interface Problem {
  code: BattlefieldError | "OutsideBattlefield";
  piece: PieceId | null;
  message: string;
}

/** Every problem, not just the first (the engine stops at one). */
export function validateState(state: EditorState): Problem[] {
  const problems: Problem[] = [];
  const report = (code: Problem["code"], piece: PieceId | null, message: string): void => {
    problems.push({ code, piece, message });
  };
  for (const side of [state.width, state.height]) {
    const ok = Number.isInteger(side) && side >= 1 && side <= battlefield_side_max;
    if (!ok) report("SideOutOfRange", null, `Sides run from 1 to ${battlefield_side_max}`);
  }
  if (state.pieces.length > terrain_count_max) {
    report("TooManyTerrain", null, `At most ${terrain_count_max} pieces`);
  }
  state.pieces.forEach((piece, index) => {
    const label = `Piece ${index}`;
    checkFootprint(state, piece, label, report);
    checkAccessPoints(piece, label, report);
    if (piece.kind === "grass" && piece.size !== grass_size) {
      report("GrassSize", piece.id, `${label}: grass is always size ${grass_size}`);
    }
    checkStack(state, piece, label, report);
  });
  return problems;
}

type Report = (code: Problem["code"], piece: PieceId | null, message: string) => void;

function checkFootprint(state: EditorState, piece: Piece, label: string, report: Report): void {
  const { footprint } = piece;
  if (footprint.length > footprint_vertex_count_max) {
    report("TooManyVertices", piece.id, `${label}: at most ${footprint_vertex_count_max} corners`);
  }
  if (!footprint.every(coordinateInRange)) {
    report("CoordinateOutOfRange", piece.id, `${label}: a corner is too far from the origin`);
    return;
  }
  if (!isConvex(footprint)) {
    report("NotConvex", piece.id, `${label}: must be convex with no straight-through corner`);
  } else if (!hasPositiveWinding(footprint)) {
    report("WrongWinding", piece.id, `${label}: corners must run clockwise on screen`);
  }
  const outside = footprint.some(
    (p) => p.x < 0 || p.y < 0 || p.x > state.width || p.y > state.height,
  );
  if (outside) report("OutsideBattlefield", piece.id, `${label}: extends past the battlefield`);
}

function coordinateInRange(p: Point): boolean {
  return Math.abs(p.x) <= terrain_coordinate_abs_max && Math.abs(p.y) <= terrain_coordinate_abs_max;
}

function checkAccessPoints(piece: Piece, label: string, report: Report): void {
  if (piece.access_points.length > access_point_count_max) {
    report(
      "TooManyAccessPoints",
      piece.id,
      `${label}: at most ${access_point_count_max} access points`,
    );
  }
  piece.access_points.forEach((access, index) => {
    if (![access.a, access.b].every(coordinateInRange)) {
      report("CoordinateOutOfRange", piece.id, `${label}: access point ${index} is too far out`);
    } else if (accessPointEdge(piece.footprint, access) === null) {
      report("AccessPointOffEdge", piece.id, `${label}: access point ${index} is not on one edge`);
    }
  });
}

/** The engine's walk: up to the depth limit, each step adds the size and follows `on`. */
function checkStack(state: EditorState, piece: Piece, label: string, report: Report): void {
  let current: PieceId | null = piece.id;
  let size_sum = 0;
  for (let depth = 0; depth < terrain_stack_depth_max && current !== null; depth += 1) {
    const here: Piece = at(state.pieces, pieceIndex(state, current));
    size_sum += here.size;
    current = here.on;
    if (current !== null && pieceIndex(state, current) < 0) {
      report("UnknownParent", piece.id, `${label}: stands on a piece that does not exist`);
      return;
    }
  }
  if (current !== null) {
    report(
      "StackTooDeep",
      piece.id,
      `${label}: stacks hold at most ${terrain_stack_depth_max} pieces`,
    );
  } else if (size_sum > effective_size_max) {
    report(
      "EffectiveSizeTooLarge",
      piece.id,
      `${label}: effective size passes ${effective_size_max}`,
    );
  }
}
