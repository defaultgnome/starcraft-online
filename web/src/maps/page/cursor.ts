// The canvas cursor: what a press here would do.
import type { Gesture, Tool } from "./interaction";

export function cursorFor(state: { tool: Tool; gesture: Gesture["kind"]; space_held: boolean }) {
  if (state.gesture === "pan") return "grabbing";
  if (state.space_held) return "grab";
  if (state.gesture === "move" || state.gesture === "vertex") return "move";
  const drawing = state.tool === "polygon" || state.tool === "rectangle" || state.tool === "access";
  return drawing ? "crosshair" : "default";
}
