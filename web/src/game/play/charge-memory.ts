// What the Charge move needs and its decision does not carry: the declared Leading Model and
// targets. Lost on a reload, when the view says them instead (`GameView.charge`).
import type { Event } from "../../gen/engine";

export interface Declared {
  leader: number;
  /** Null when the declaration was not heard. */
  targets: number[] | null;
}

export function createChargeMemory() {
  const leaders = new Map<number, number>();
  const targets = new Map<number, number[]>();
  return {
    declare: (unit: number, leader: number) => void leaders.set(unit, leader),
    heard(events: Event[]) {
      for (const event of events) {
        if ("charge_declared" in event) {
          targets.set(event.charge_declared.unit, event.charge_declared.targets);
        }
      }
    },
    of: (unit: number): Declared => ({
      leader: leaders.get(unit) ?? 0,
      targets: targets.get(unit) ?? null,
    }),
  };
}
