// Stacking (`on`) and groups, by piece id. Every walk is bounded by the stack depth limit.
import { effective_size_max, terrain_stack_depth_max } from "../limits";
import { at } from "./assert";
import type { EditorState, PieceId } from "./state";

export function pieceIndex(state: EditorState, id: PieceId): number {
  return state.pieces.findIndex((piece) => piece.id === id);
}

/** Sizes along the `on` chain from `id` down, at most `terrain_stack_depth_max` pieces. */
export function effectiveSize(state: EditorState, id: PieceId): number {
  let total = 0;
  let current: PieceId | null = id;
  for (let depth = 0; depth < terrain_stack_depth_max && current !== null; depth += 1) {
    const index = pieceIndex(state, current);
    if (index < 0) break;
    const piece = at(state.pieces, index);
    total += piece.size;
    current = piece.on;
  }
  return total;
}

/** Pieces in the stack from `id` to the ground; null if it has a cycle, is too deep or dangles. */
export function stackDepth(state: EditorState, id: PieceId): number | null {
  let current: PieceId | null = id;
  for (let depth = 1; depth <= terrain_stack_depth_max; depth += 1) {
    const index: number = current === null ? -1 : pieceIndex(state, current);
    if (index < 0) return null;
    current = at(state.pieces, index).on;
    if (current === null) return depth;
  }
  return null;
}

/** `id` and the other members of its group, in list order. */
export function groupMembers(state: EditorState, id: PieceId): PieceId[] {
  const index = pieceIndex(state, id);
  if (index < 0) return [];
  const group = at(state.pieces, index).group;
  if (group === null) return [id];
  return state.pieces.filter((piece) => piece.group === group).map((piece) => piece.id);
}

/** `ids` with their group members and everything stacked on them (transitively), list order. */
export function expandSelection(state: EditorState, ids: readonly PieceId[]): PieceId[] {
  const chosen = new Set<PieceId>(ids.filter((id) => pieceIndex(state, id) >= 0));
  // Each pass adds at least one piece or stops, so `pieces.length` passes reach every one.
  for (let pass = 0; pass <= state.pieces.length; pass += 1) {
    const before = chosen.size;
    for (const piece of state.pieces) {
      const grouped = piece.group !== null && groupHasChosen(state, chosen, piece.group);
      const stacked = piece.on !== null && chosen.has(piece.on);
      if (grouped || stacked) chosen.add(piece.id);
    }
    if (chosen.size === before) break;
  }
  return state.pieces.filter((piece) => chosen.has(piece.id)).map((piece) => piece.id);
}

function groupHasChosen(state: EditorState, chosen: ReadonlySet<PieceId>, group: number): boolean {
  return state.pieces.some((piece) => piece.group === group && chosen.has(piece.id));
}

/** `ids` with their group members only. */
export function expandGroups(state: EditorState, ids: readonly PieceId[]): PieceId[] {
  const chosen = new Set<PieceId>(ids.filter((id) => pieceIndex(state, id) >= 0));
  for (const id of [...chosen]) for (const member of groupMembers(state, id)) chosen.add(member);
  return state.pieces.filter((piece) => chosen.has(piece.id)).map((piece) => piece.id);
}

/** A reason the stacks of `state` break the rules (no cycle, depth, effective size), else null. */
export function stackProblem(state: EditorState): string | null {
  for (const piece of state.pieces) {
    if (stackDepth(state, piece.id) === null)
      return "A stack cannot loop or hold more than four pieces";
    if (effectiveSize(state, piece.id) > effective_size_max) return "A stack is too large";
  }
  return null;
}

/** Pieces whose own stack breaks a rule (loop, depth, effective size). */
export function brokenStacks(state: EditorState): Set<PieceId> {
  const broken = new Set<PieceId>();
  for (const piece of state.pieces) {
    const bad =
      stackDepth(state, piece.id) === null || effectiveSize(state, piece.id) > effective_size_max;
    if (bad) broken.add(piece.id);
  }
  return broken;
}

/** Would `on = parent` keep every stack valid (no self, no cycle, depth, effective size)? */
export function canStackOn(state: EditorState, id: PieceId, parent: PieceId | null): boolean {
  const index = pieceIndex(state, id);
  if (index < 0) return false;
  if (parent !== null && pieceIndex(state, parent) < 0) return false;
  const pieces = state.pieces.map((piece) => (piece.id === id ? { ...piece, on: parent } : piece));
  return stackProblem({ ...state, pieces }) === null;
}
