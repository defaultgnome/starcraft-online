import { expect, test } from "vitest";
import {
  type GestureContext,
  type GestureEvent,
  type GestureState,
  gestureStep,
  idle,
  type Pointer,
} from "./gestures";

// Screen px are world units here. Unit 1 sits left of x=100, Unit 2 right of x=200.
const context: GestureContext = {
  ruler_on: false,
  hit: (world) => {
    if (world.x < 100) return { unit: 1, model: 2 };
    return world.x > 200 ? { unit: 2, model: 0 } : null;
  },
  draggable: (unit) => unit === 1,
  world: (screen) => ({ x: screen.x, y: screen.y }),
  clamp: (world) => world,
};

const pointer = (x: number, y: number, extra: Partial<Pointer> = {}): Pointer => ({
  id: 1,
  screen: { x, y },
  button: 0,
  type: "mouse",
  time: 0,
  ...extra,
});
const down = (x: number, y: number, extra?: Partial<Pointer>): GestureEvent => ({
  kind: "down",
  pointer: pointer(x, y, extra),
});
const move = (x: number, y: number, extra?: Partial<Pointer>): GestureEvent => ({
  kind: "move",
  pointer: pointer(x, y, extra),
});
const up = (x: number, y: number, extra?: Partial<Pointer>): GestureEvent => ({
  kind: "up",
  pointer: pointer(x, y, extra),
});

function run(events: GestureEvent[], with_context: GestureContext = context) {
  let state: GestureState = idle;
  const effects = [];
  for (const event of events) {
    const step = gestureStep(state, event, with_context);
    state = step.state;
    if (step.effect !== null) effects.push(step.effect);
  }
  return { state, effects };
}

test("a press that stays within the slop is a tap", () => {
  const { effects } = run([down(150, 50), move(153, 50), up(153, 50)]);
  expect(effects).toEqual([{ kind: "tap", unit: null, world: { x: 153, y: 50 }, double: false }]);
  expect(run([down(300, 0), up(300, 0)]).effects).toMatchObject([{ kind: "tap", unit: 2 }]);
});

test("a finger has a wider slop", () => {
  const touch = { type: "touch" } as const;
  const { effects } = run([down(150, 0, touch), move(160, 0, touch), up(160, 0, touch)]);
  expect(effects).toMatchObject([{ kind: "tap" }]);
});

test("past the slop, empty board and Units that may not move are panned", () => {
  const { effects, state } = run([down(300, 0), move(310, 5), move(312, 5), up(312, 5)]);
  expect(effects).toEqual([
    { kind: "pan", dx: 10, dy: 5 },
    { kind: "pan", dx: 2, dy: 0 },
  ]);
  expect(state.mode.kind).toBe("idle");
});

test("the middle button pans even over a draggable Unit", () => {
  const middle = { button: 1 };
  const { effects } = run([down(50, 0, middle), move(70, 0, middle), up(70, 0, middle)]);
  expect(effects).toEqual([{ kind: "pan", dx: 20, dy: 0 }]);
});

test("the right button does nothing", () => {
  const right = { button: 2 };
  expect(run([down(50, 0, right), move(70, 0, right), up(70, 0, right)]).effects).toEqual([]);
});

test("a drag from a draggable Unit moves its Leading Model", () => {
  const { effects } = run([down(50, 0), move(70, 0), up(80, 0)]);
  const drag = { unit: 1, leading_model: 2 };
  expect(effects).toEqual([
    { kind: "drag", drag: { ...drag, phase: "move", to: { x: 70, y: 0 } } },
    { kind: "drag", drag: { ...drag, phase: "end", to: { x: 80, y: 0 } } },
  ]);
});

test("a finger's ghost sits above it", () => {
  const touch = { type: "touch" } as const;
  const { effects } = run([down(50, 100, touch), move(80, 100, touch)]);
  expect(effects).toMatchObject([{ drag: { to: { x: 80, y: 52 } } }]);
});

test("a cancel or an abort cancels the drag", () => {
  const cancelled = run([down(50, 0), move(70, 0), { kind: "cancel", id: 1 }]);
  expect(cancelled.effects[1]).toMatchObject({ drag: { phase: "cancel" } });
  expect(cancelled.state.mode.kind).toBe("idle");
  const aborted = run([down(50, 0), move(70, 0), { kind: "abort" }, move(90, 0), up(90, 0)]);
  expect(aborted.effects).toHaveLength(2);
  expect(aborted.effects[1]).toMatchObject({ drag: { phase: "cancel" } });
});

test("a second finger cancels the drag and pinches; a third is ignored", () => {
  const second = { id: 2 };
  const third = { id: 3 };
  const { effects, state } = run([
    down(50, 0),
    move(70, 0),
    down(170, 0, second),
    down(500, 500, third),
    move(600, 600, third),
    move(270, 0, second),
  ]);
  expect(effects.slice(1)).toEqual([
    { kind: "drag", drag: { phase: "cancel", unit: 1, leading_model: 2, to: { x: 70, y: 0 } } },
    { kind: "pinch", at: { x: 170, y: 0 }, factor: 2, dx: 50, dy: 0 },
  ]);
  expect(state.pointers).toHaveLength(2);
});

test("after a pinch the finger that stays does nothing until it lifts", () => {
  const second = { id: 2 };
  const { effects, state } = run([
    down(150, 0),
    down(170, 0, second),
    up(170, 0, second),
    move(10, 0),
    up(10, 0),
  ]);
  expect(effects).toEqual([]);
  expect(state.mode.kind).toBe("idle");
});

test("the ruler follows the pointer and stays after release", () => {
  const ruling = { ...context, ruler_on: true };
  const { state, effects } = run([down(50, 0), move(120, 0), up(300, 0)], ruling);
  expect(effects).toEqual([]);
  expect(state.ruler).toEqual({ a: { x: 50, y: 0 }, b: { x: 300, y: 0 }, a_unit: 1, b_unit: 2 });
  expect(gestureStep(state, { kind: "clear_ruler" }, ruling).state.ruler).toBeNull();
});

test("hover moves are ignored", () => {
  expect(run([move(10, 10)]).effects).toEqual([]);
});

test("a second finger gives back the reading the ruler had before the first", () => {
  const ruling = { ...context, ruler_on: true };
  const second = { id: 2 };
  const before = run([down(50, 0), up(300, 0)], ruling).state.ruler;
  const events = [down(50, 0), up(300, 0), down(120, 0), move(130, 0), down(170, 0, second)];
  expect(run(events, ruling).state.ruler).toEqual(before);
  expect(run([down(120, 0), down(170, 0, second)], ruling).state.ruler).toBeNull();
});

test("a tap's point is rounded and clamped like every point sent to the engine", () => {
  const clamping: GestureContext = {
    ...context,
    clamp: (world) => ({ x: Math.max(Math.round(world.x), 0), y: Math.round(world.y) }),
  };
  const { effects } = run([down(-3.4, 0.2), up(-3.4, 0.2)], clamping);
  expect(effects).toMatchObject([{ kind: "tap", world: { x: 0, y: 0 } }]);
});

test("marks a second tap near the first, in time, as a double", () => {
  const at = (time: number) => ({ time });
  const { effects, state } = run([
    down(150, 50, at(0)),
    up(150, 50, at(10)),
    down(152, 50, at(100)),
    up(152, 50, at(110)),
    down(152, 50, at(200)),
    up(152, 50, at(210)),
  ]);
  expect(effects.map((effect) => effect.kind === "tap" && effect.double)).toEqual([
    false,
    true,
    false,
  ]);
  // The double used both taps up: the third starts a new pair.
  expect(state.last_tap).toEqual({ screen: { x: 152, y: 50 }, time: 210 });
});

test("does not mark a slow or a far second tap as a double", () => {
  const slow = run([
    down(150, 50),
    up(150, 50),
    down(150, 50, { time: 400 }),
    up(150, 50, { time: 400 }),
  ]);
  expect(slow.effects).toMatchObject([{ double: false }, { double: false }]);
  const far = run([
    down(150, 50),
    up(150, 50),
    down(170, 50, { time: 50 }),
    up(170, 50, { time: 50 }),
  ]);
  expect(far.effects).toMatchObject([{ double: false }, { double: false }]);
});

test("a drag or a pan between two taps ends the pair", () => {
  const at = (time: number) => ({ time });
  const dragged = run([
    down(150, 50, at(0)),
    up(150, 50, at(10)),
    down(50, 0, at(20)),
    move(70, 0, at(30)),
    up(70, 0, at(40)),
    down(150, 50, at(50)),
    up(150, 50, at(60)),
  ]);
  expect(dragged.effects.filter((effect) => effect.kind === "tap")).toMatchObject([
    { double: false },
    { double: false },
  ]);
  const panned = run([
    down(150, 50, at(0)),
    up(150, 50, at(10)),
    down(300, 0, at(20)),
    move(320, 0, at(30)),
    up(320, 0, at(40)),
    down(150, 50, at(50)),
    up(150, 50, at(60)),
  ]);
  expect(panned.effects.filter((effect) => effect.kind === "tap")).toMatchObject([
    { double: false },
    { double: false },
  ]);
});
