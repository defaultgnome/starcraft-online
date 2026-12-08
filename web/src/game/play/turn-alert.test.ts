import { describe, expect, it } from "vitest";
import { turnAlert } from "./turn-alert";

const quiet = { title_prefix: null, favicon: "normal", sound: false };

describe("turnAlert", () => {
  it("alerts a background tab on its turn, sounding only as the turn arrives", () => {
    const alert = { title_prefix: "Your turn", favicon: "turn" };
    expect(turnAlert({ hidden: true, yours: true, was_yours: false })).toEqual({
      ...alert,
      sound: true,
    });
    expect(turnAlert({ hidden: true, yours: true, was_yours: true })).toEqual({
      ...alert,
      sound: false,
    });
  });

  it("stays quiet in the foreground or out of turn", () => {
    expect(turnAlert({ hidden: false, yours: true, was_yours: false })).toEqual(quiet);
    expect(turnAlert({ hidden: true, yours: false, was_yours: true })).toEqual(quiet);
  });
});
