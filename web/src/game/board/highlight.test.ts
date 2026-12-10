import { describe, expect, it } from "vitest";
import type { GameView, Unit } from "../../gen/engine";
import { glowOf, isSpent, tooltipOf } from "./highlight";

const unit = (extra: Partial<Unit> = {}) =>
  ({
    id: 1,
    owner: 0,
    deployed: true,
    models: [{}, {}, {}],
    model_count_starting: 5,
    activated_in: null,
    ...extra,
  }) as unknown as Unit;
const view = { phase: "movement" } as unknown as GameView;

describe("an activated Unit", () => {
  it("is spent once it activated in this phase", () => {
    expect(isSpent(unit(), view)).toBe(false);
    expect(isSpent(unit({ activated_in: "movement" }), view)).toBe(true);
    expect(isSpent(unit({ activated_in: "assault" }), view)).toBe(false);
  });
});

describe("the tooltip", () => {
  it("lists Models and state in full, the name and Models in minimal", () => {
    const marauder = { name: "Marauder", models_alive: 2, models_max: 4, activated: true };
    expect(tooltipOf(marauder, "full")).toEqual(["Marauder", "Models 2/4", "Activated"]);
    expect(tooltipOf({ ...marauder, activated: false }, "full")[2]).toBe("Not activated");
    expect(tooltipOf(marauder, "minimal")).toEqual(["Marauder", "Models 2/4"]);
  });
});

describe("the glow", () => {
  it("follows effects and reduced motion", () => {
    expect(glowOf("full", false)).toBe("pulse");
    expect(glowOf("subtle", false)).toBe("still");
    expect(glowOf("full", true)).toBe("still");
    expect(glowOf("off", false)).toBe("still");
  });
});
