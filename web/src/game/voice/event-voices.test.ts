import { describe, expect, it } from "vitest";
import type { Event, GameView } from "../../gen/engine";
import { eventVoices } from "./event-voices.ts";
// What the engine emitted for a Ravager Morph of the second of two Roaches (Unit 1 into Unit 3).
import morph_batch from "./morph-batch.json";

const viewOf = (...units: [number, string][]) =>
  ({ units: units.map(([id, profile]) => ({ id, profile })) }) as unknown as GameView;
const view = viewOf([1, "marine"], [2, "zergling"]);
const moved: Event = { leading_model_moved: { unit: 1, model: 0, path: [], facing: 0 } };
const follower: Event = { model_moved: { unit: 1, model: 1, to: { x: 0, y: 0 }, facing: 0 } };
const attacked: Event = { attack_declared: { unit: 1, weapon: 0, target: 2, spotter: null } };
const died: Event = { model_removed: { unit: 2, model: 0 } };

describe("event voices", () => {
  it("hears a move, an attack and a death", () => {
    expect(eventVoices([moved, attacked, died], view)).toEqual([
      { profile: "marine", action: "move" },
      { profile: "marine", action: "attack" },
      { profile: "zergling", action: "death" },
    ]);
  });

  it("says an action once per batch per Unit", () => {
    expect(eventVoices([moved, follower, moved, attacked, attacked, died, died], view)).toEqual([
      { profile: "marine", action: "move" },
      { profile: "marine", action: "attack" },
      { profile: "zergling", action: "death" },
    ]);
  });

  it("lets two Units of one profile both speak", () => {
    const mirror = viewOf([1, "marine"], [3, "marine"]);
    const other: Event = { leading_model_moved: { unit: 3, model: 0, path: [], facing: 0 } };
    expect(eventVoices([moved, other], mirror)).toHaveLength(2);
  });

  it("is silent about everything else", () => {
    const passed: Event = { player_passed: { player: 0 } };
    expect(eventVoices([passed, follower, { unit_removed: { unit: 1 } }], view)).toEqual([]);
  });

  it("says no death for the Models a MORPH takes, and still says the others'", () => {
    const morphed = viewOf([1, "roach"], [2, "zergling"], [3, "ravager"]);
    const batch = morph_batch as unknown as Event[];
    expect(eventVoices([...batch, died], morphed)).toEqual([
      { profile: "ravager", action: "move" },
      { profile: "zergling", action: "death" },
    ]);
    // A Model of the source lost afterwards (paid away, R-105) did die.
    const consumed: Event = { model_removed: { unit: 1, model: 0 } };
    expect(eventVoices([...batch, consumed], morphed)).toContainEqual({
      profile: "roach",
      action: "death",
    });
  });

  it("finds a Unit that is no longer in the view in the one before", () => {
    expect(eventVoices([died], viewOf(), view)).toEqual([{ profile: "zergling", action: "death" }]);
    expect(eventVoices([died], viewOf())).toEqual([]);
  });
});
