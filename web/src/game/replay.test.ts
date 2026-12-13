import { describe, expect, test } from "vitest";
import type { Engine } from "../engine/engine";
import type { Event, GameView } from "../gen/engine";
import { createReplay, roundStarts } from "./replay";

const start = { round: 1 } as GameView;

/** Counts calls; a view's round grows by one per event applied. */
function fakeEngine() {
  const calls = { applied: 0 };
  const engine = {
    applyEvents(view: GameView, events: Event[]) {
      calls.applied += 1;
      return { ok: { view: { ...view, round: view.round + events.length }, hash: "" } };
    },
  } as unknown as Engine;
  return { engine, calls };
}

const step: Event[] = [{ round_started: { round: 2 } } as Event];
const other: Event[] = [{ activation_started: { player: 0 } }];

describe("createReplay", () => {
  const steps = Array.from({ length: 45 }, () => other);

  test("the view at each position is the start with that many actions applied", () => {
    const replay = createReplay(fakeEngine().engine, start, steps);
    for (let position = 0; position <= steps.length; position++) {
      expect(replay.viewAt(position)).toEqual({ ok: { round: 1 + position } });
    }
  });

  test("a step back starts from a kept view", () => {
    const { engine, calls } = fakeEngine();
    const replay = createReplay(engine, start, steps);
    replay.viewAt(45);
    calls.applied = 0;
    expect(replay.viewAt(44)).toEqual({ ok: { round: 45 } });
    expect(calls.applied).toBeLessThanOrEqual(1);
  });

  test("an engine failure is passed on", () => {
    const engine = { applyEvents: () => ({ failure: "no" }) } as unknown as Engine;
    expect(createReplay(engine, start, steps).viewAt(45)).toEqual({ failure: "no" });
  });
});

test("a Round starts at the position right after its round_started", () => {
  expect(roundStarts([other, step, other])).toEqual([{ round: 2, position: 2 }]);
});
