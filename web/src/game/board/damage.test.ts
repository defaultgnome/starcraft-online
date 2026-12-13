import { describe, expect, it } from "vitest";
import type { Decision, Event, GameView, Unit } from "../../gen/engine";
import { floatRunning, floatsAfter, leadersAfter, damageMarkOf } from "./damage";

const model = (x: number) => ({
  position: { x, y: 0 },
  base: { circle: { radius: 63 } },
  facing: 0,
  damage: 0,
});
const viewOf = (xs: number[]) => ({ units: [{ id: 1, models: xs.map(model) }] }) as GameView;
const dealt = (amount: number): Event => ({ damage_dealt: { unit: 1, amount } });

describe("floatsAfter", () => {
  const view = viewOf([100, 200]);
  const told = { view, from: view, leaders: new Map(), now_ms: 1000, duration_ms: 1000 };

  it("floats a Unit's Damage over its Leading Model, summed", () => {
    const leaders = new Map([[1, 1]]);
    const floats = floatsAfter([], [dealt(2), dealt(3)], { ...told, leaders });
    expect(floats).toEqual([
      { unit: 1, amount: 5, at: { x: 200, y: 0 }, reach: 63, started_ms: 1000, duration_ms: 1000 },
    ]);
  });

  it("floats over where a destroyed Unit stood", () => {
    const [float] = floatsAfter([], [dealt(2)], { ...told, view: viewOf([]) });
    expect(float?.at).toEqual({ x: 100, y: 0 });
  });

  it("adds to a number still in the air and drops a spent one", () => {
    const first = floatsAfter([], [dealt(2)], told);
    expect(floatsAfter(first, [dealt(1)], { ...told, now_ms: 1500 })[0]?.amount).toBe(3);
    expect(floatsAfter(first, [dealt(1)], { ...told, now_ms: 2000 })[0]?.amount).toBe(1);
    expect(floatsAfter(first, [], { ...told, now_ms: 2000 })).toEqual([]);
  });

  it("runs for its duration only", () => {
    const [float] = floatsAfter([], [dealt(2)], told);
    expect(float && floatRunning(float, 1999)).toBe(true);
    expect(float && floatRunning(float, 2000)).toBe(false);
  });
});

describe("leadersAfter", () => {
  const moved: Event = { leading_model_moved: { unit: 1, model: 2, path: [], facing: 0 } };
  const removed = (index: number): Event => ({ model_removed: { unit: 1, model: index } });

  it("remembers the Model last moved as Leading Model, as earlier Models leave", () => {
    const held = leadersAfter(new Map(), [moved]);
    expect(held.get(1)).toBe(2);
    expect(leadersAfter(held, [removed(0)]).get(1)).toBe(1);
    expect(leadersAfter(held, [removed(3)]).get(1)).toBe(2);
    expect(leadersAfter(held, [removed(2)]).has(1)).toBe(false);
  });

  it("forgets a Unit that leaves the board", () => {
    const held = leadersAfter(new Map(), [moved]);
    expect(leadersAfter(held, [{ unit_returned_to_reserves: { unit: 1 } }]).has(1)).toBe(false);
  });
});

describe("damageMarkOf", () => {
  const unit = (damage: number, first_model_removed = false) =>
    ({ damage, first_model_removed, models: [model(0), model(1)] }) as unknown as Unit;

  it("marks nothing on a Unit at full strength", () => {
    expect(damageMarkOf(unit(0), 2, undefined, undefined)).toBeNull();
  });

  it("shows the Hit Points lost on the Leading Model, else the first", () => {
    expect(damageMarkOf(unit(3), null, 1, undefined)).toEqual({
      model: 1,
      kind: "lost",
      amount: 3,
    });
    expect(damageMarkOf(unit(3), null, 7, undefined)).toEqual({
      model: 0,
      kind: "lost",
      amount: 3,
    });
  });

  it("shows the Shield left while the Damage has not passed it", () => {
    expect(damageMarkOf(unit(1), 3, undefined, undefined)).toEqual({
      model: 0,
      kind: "shield",
      amount: 2,
    });
    expect(damageMarkOf(unit(3), 3, undefined, undefined)).toEqual({
      model: 0,
      kind: "shield",
      amount: 0,
    });
  });

  it("counts only what passed the Shield as Hit Points lost", () => {
    expect(damageMarkOf(unit(5), 3, undefined, undefined)).toEqual({
      model: 0,
      kind: "lost",
      amount: 2,
    });
  });

  it("has no Shield once the first Model is gone", () => {
    expect(damageMarkOf(unit(1, true), 3, undefined, undefined)).toEqual({
      model: 0,
      kind: "lost",
      amount: 1,
    });
  });

  it("marks nothing while the Unit's casualties are being picked", () => {
    const picking = (id: number) => ({ casualties: { unit: id } }) as Decision;
    const hurt = { ...unit(7), id: 1 };
    expect(damageMarkOf(hurt, null, undefined, picking(1))).toBeNull();
    expect(damageMarkOf(hurt, null, undefined, picking(2))).not.toBeNull();
  });
});
