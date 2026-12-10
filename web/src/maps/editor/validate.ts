// The editor's checks: the engine's load check (`engine/src/battlefield.zig` `checkAll`) in the
// editor's words, plus the editor's own rule that pieces stay inside the battlefield.
import type { BattlefieldFault, BattlefieldProblem } from "../../gen/engine";
import {
  access_point_count_max,
  battlefield_side_max,
  effective_size_max,
  footprint_vertex_count_max,
  grass_size,
  terrain_count_max,
  terrain_stack_depth_max,
} from "../limits";
import type { EditorState, Piece, PieceId } from "./state";

export interface Problem {
  /** The engine's fault as PascalCase (`NotConvex`), or the editor's `OutsideBattlefield`. */
  code: string;
  piece: PieceId | null;
  message: string;
}

/** What each fault says after "Piece n: "; `access` names the access point at fault. */
const fault_text: Record<BattlefieldFault, (access: number | null) => string> = {
  side_out_of_range: () => `Sides run from 1 to ${battlefield_side_max}`,
  too_many_terrain: () => `At most ${terrain_count_max} pieces`,
  too_many_vertices: () => `at most ${footprint_vertex_count_max} corners`,
  coordinate_out_of_range: (access) =>
    access === null
      ? "a corner is too far from the origin"
      : `access point ${access} is too far out`,
  not_convex: () => "must be convex with no straight-through corner",
  wrong_winding: () => "corners must run clockwise on screen",
  too_many_access_points: () => `at most ${access_point_count_max} access points`,
  access_point_off_edge: (access) => `access point ${access} is not on one edge`,
  unknown_parent: () => "stands on a piece that does not exist",
  stack_too_deep: () => `stacks hold at most ${terrain_stack_depth_max} pieces`,
  effective_size_too_large: () => `effective size passes ${effective_size_max}`,
  grass_size: () => `grass is always size ${grass_size}`,
};

const footprint_faults: readonly BattlefieldFault[] = [
  "too_many_vertices",
  "coordinate_out_of_range",
  "not_convex",
  "wrong_winding",
];

/**
 * Every problem: the engine's `found` (empty until it has answered) and the editor's own, the
 * battlefield's first, then each piece's with its outline first.
 */
export function validateState(state: EditorState, found: readonly BattlefieldProblem[]): Problem[] {
  const problems = found.filter((p) => p.piece === null).map((p) => problemOf(state, p));
  state.pieces.forEach((piece, index) => {
    const own = found.filter((p) => p.piece === index);
    const outline = own.filter(
      (p) => p.access_point === null && footprint_faults.includes(p.fault),
    );
    problems.push(...outline.map((p) => problemOf(state, p)));
    // A corner out of range is already said, and would be past the battlefield too.
    const far = outline.some((p) => p.fault === "coordinate_out_of_range");
    if (!far && outside(state, piece)) {
      const message = `Piece ${index}: extends past the battlefield`;
      problems.push({ code: "OutsideBattlefield", piece: piece.id, message });
    }
    const rest = own.filter((p) => !outline.includes(p));
    problems.push(...rest.map((p) => problemOf(state, p)));
  });
  return problems;
}

function problemOf(state: EditorState, problem: BattlefieldProblem): Problem {
  const code = problem.fault.replace(/(^|_)([a-z])/g, (_, _start, letter: string) =>
    letter.toUpperCase(),
  );
  const text = fault_text[problem.fault](problem.access_point);
  if (problem.piece === null) return { code, piece: null, message: text };
  const piece = state.pieces[problem.piece]?.id ?? null;
  return { code, piece, message: `Piece ${problem.piece}: ${text}` };
}

function outside(state: EditorState, piece: Piece): boolean {
  return piece.footprint.some((p) => p.x < 0 || p.y < 0 || p.x > state.width || p.y > state.height);
}
