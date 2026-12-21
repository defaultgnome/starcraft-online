import { describe, expect, it } from "vitest";
import type { ContentData } from "../../gen/data";
import type { GameView } from "../../gen/engine";
import {
  asksBesideColumns,
  asksQuestion,
  columnSide,
  decisionLine,
  deciderOf,
  passLabel,
  topDecision,
  turnLine,
} from "./decision";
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

describe("the turn pill", () => {
  it("says what is asked of you per decision", () => {
    expect(turnLine(activation(), content, view)).toBe("Your activation: pick a Unit");
    expect(turnLine(choice("colour"), content, view)).toBe("Your decision");
    expect(turnLine(abilityInput(), content, view)).toBe("An ability asks for input");
  });

  it("asks a question only for choices, draft picks and reaction windows", () => {
    expect(asksQuestion(choice("colour"))).toBe(true);
    expect(asksQuestion(draftPick("pick_mission", [0, 1]))).toBe(true);
    expect(asksQuestion(reactionWindow())).toBe(true);
    expect(asksQuestion(activation())).toBe(false);
    expect(asksQuestion(unitTurn())).toBe(false);
  });
});

describe("a choice beside the columns", () => {
  it("is only who activates first", () => {
    expect(asksBesideColumns(choice("first_activation"))).toBe(true);
    expect(asksBesideColumns(choice("colour"))).toBe(false);
    expect(asksBesideColumns(activation())).toBe(false);
  });

  it("puts each seat's option by its column: you on the right, a spectator in seat order", () => {
    expect([columnSide(0, 0), columnSide(1, 0)]).toEqual(["right", "left"]);
    expect([columnSide(0, 1), columnSide(1, 1)]).toEqual(["left", "right"]);
    expect([columnSide(0, null), columnSide(1, null)]).toEqual(["left", "right"]);
  });
});
