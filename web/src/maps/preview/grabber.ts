// Dragging the two line-of-sight viewpoints. A press near one grabs it; the moves and the
// release that follow belong to the drag whatever button they report (a real pointermove
// carries button -1), so only the press checks the button.
import type { PointerInput } from "../page/interaction";
import type { PointerPhase } from "../page/page-state";
import type { Point } from "../schema";
import { type Sight, viewpointAt } from "./model";

const primary_button = 0;

export interface Grabber {
  /** True when the event belongs to a viewpoint drag, so the editor must not see it. */
  handle(phase: PointerPhase, input: PointerInput): boolean;
  /** The pointer was lost mid-drag. */
  cancel(): void;
}

export function createGrabber(deps: {
  sight: () => Sight;
  /** World units within which a press grabs a viewpoint. */
  reach: () => number;
  /** Where a viewpoint dragged to `world` ends up. */
  place: (world: Point) => Point;
  move: (which: "a" | "b", to: Point) => void;
}): Grabber {
  let grabbed: "a" | "b" | null = null;
  return {
    handle(phase, input) {
      if (phase === "down") {
        if (input.button !== primary_button) return false;
        grabbed = viewpointAt(deps.sight(), input.world, deps.reach());
        return grabbed !== null;
      }
      if (grabbed === null) return false;
      deps.move(grabbed, deps.place(input.world));
      if (phase === "up") grabbed = null;
      return true;
    },
    cancel() {
      grabbed = null;
    },
  };
}
