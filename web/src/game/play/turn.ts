// Turning (R-192): the player picks the way a Model ends facing, in 64 steps, only while staging
// an Action. These are plain values; the picks keep the facing.
import type { Base } from "../../gen/engine";
import { facing_steps } from "../board/base-shape";

/** One key press with Shift, or one press of a turn button: 45 degrees. */
export const wide_step = 8;

/** `facing` turned by `step` (negative: left), always in 0..63. */
export function turned(facing: number, step: number): number {
  return (((facing + step) % facing_steps) + facing_steps) % facing_steps;
}

/** Only a Base that is not round looks different turned. */
export function turnable(base: Base): boolean {
  return !("circle" in base);
}
