import { describe, expect, it } from "vitest";
import type { ContentData } from "../../gen/data";
import type { GameView } from "../../gen/engine";
import { decisionLine, deciderOf, passLabel, topDecision } from "./decision";
import {
  abilityInput,
  activation,
  choice,
  draftPick,
  reactionWindow,
  unitTurn,
} from "./test-decisions";

const content = { units: [] } as unknown as ContentData;
const names: [string, string] = ["Mira", "Vex"];
const view = { decisions: [], units: [] } as unknown as GameView;

describe("the decision on top", () => {
  it("is the last of the stack, and names who decides", () => {
    const stack = { decisions: [activation(0), reactionWindow(1)] } as unknown as GameView;
    expect(topDecision(stack)).toEqual(reactionWindow(1));
    expect(topDecision(view)).toBeNull();
    expect(deciderOf(reactionWindow(1))).toBe(1);
  });

  it("labels Pass by what it does, or has none", () => {
    expect(passLabel(activation())).toBe("Pass");
    expect(passLabel(unitTurn())).toBe("End activation");
    expect(passLabel(reactionWindow())).toBe("Decline");
    expect(passLabel(abilityInput())).toBe("Decline");
    expect(passLabel(choice("colour"))).toBeNull();
  });

  it("says who is waited for and for what", () => {
    expect(decisionLine(choice("first_activation", 0, 1), names, content, view)).toBe(
      "Waiting for Vex: choose who activates first",
    );
    expect(decisionLine(draftPick("pick_mission", [0, 1]), names, content, view)).toBe(
      "Waiting for Mira: pick the Mission",
    );
  });
});
