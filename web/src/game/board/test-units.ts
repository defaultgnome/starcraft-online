// Builders for the board's tests.
import type { Unit } from "../../gen/engine";

export function unitAt(id: number, at: [number, number][], extra: Partial<Unit> = {}): Unit {
  const models = at.map(([x, y]) => ({
    position: { x, y },
    base: { circle: { radius: 50 } },
    facing: 0,
    damage: 0,
  }));
  return { id, owner: 0, deployed: true, destroyed: false, models, ...extra } as Unit;
}
