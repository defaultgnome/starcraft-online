// Which mouse cursor the board shows, from what the pointer is doing and what is under it.

export interface CursorState {
  space_held: boolean;
  /** A pan or a Leading Model drag is running. */
  gripping: boolean;
  /** Under the pointer: a Leading Model that may be dragged, any other Model, or nothing. */
  over: "draggable" | "model" | null;
}

export function boardCursor(state: CursorState): string {
  if (state.gripping) return "grabbing";
  if (state.space_held) return "grab";
  if (state.over === "draggable") return "move";
  return state.over === "model" ? "pointer" : "default";
}
