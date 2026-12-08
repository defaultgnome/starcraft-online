import { describe, expect, it } from "vitest";
import type { Event } from "../../gen/engine";
import { rollLabel, rollsOf, succeeds } from "./rolls";

const rolled: Event = {
  dice_rolled: { results: [5, 2], player: 1, purpose: "armour", target_number: 4 },
};

describe("rolls", () => {
  it("takes the dice rolls out of the events, in order", () => {
    const events: Event[] = [{ player_passed: { player: 0 } }, rolled];
    expect(rollsOf(events)).toEqual([
      { results: [5, 2], player: 1, purpose: "armour", target_number: 4 },
    ]);
  });

  it("names the purpose", () => {
    expect(rollLabel("hit")).toBe("Hit Roll");
    expect(rollLabel("charge")).toBe("Charge Roll");
    expect(rollLabel("roll_off")).toBe("Roll-Off");
  });

  it("counts a die at or over the target, and none without a target", () => {
    expect(succeeds(4, 4)).toBe(true);
    expect(succeeds(3, 4)).toBe(false);
    expect(succeeds(6, null)).toBe(false);
  });
});
