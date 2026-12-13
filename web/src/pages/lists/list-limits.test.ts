import { describe, expect, it } from "vitest";
import type { Limits } from "../../gen/api";
import {
  chosenScale,
  repairedCards,
  shown,
  keptCards,
  limitsForChoice,
  pickable,
  scaleChoice,
  toggleCard,
  withMinerals,
} from "./list-limits";

const missions = [
  { id: "supply_drop", engagement_scale: "standard" },
  { id: "frontlines", engagement_scale: "standard" },
  { id: "supply_drop_skirmish", engagement_scale: "skirmish" },
] as const;

describe("list limits", () => {
  it("tells a scale from Custom", () => {
    expect(scaleChoice({ scale: "standard" })).toBe("standard");
    expect(scaleChoice({ custom: { minerals_max: 500, gas_max: 7 } })).toBe("custom");
  });

  it("starts Custom from what the engine gave, and keeps the limits until it has", () => {
    const start = { minerals_max: 1000, gas_max: 100 };
    expect(limitsForChoice("custom", { scale: "skirmish" }, start)).toEqual({ custom: start });
    expect(limitsForChoice("custom", { scale: "skirmish" }, null)).toEqual({ scale: "skirmish" });
    const own: Limits = { custom: { minerals_max: 500, gas_max: 7 } };
    expect(limitsForChoice("standard", own, null)).toEqual({ scale: "standard" });
  });

  it("offers the cards of the scale; under Custom, those of the scale of the cards chosen", () => {
    const ids = (limits: Limits) => pickable(missions, limits).map((card) => card.id);
    expect(ids({ scale: "skirmish" })).toEqual(["supply_drop_skirmish"]);
    expect(ids({ scale: "standard" })).toEqual(["supply_drop", "frontlines"]);
    const custom: Limits = { custom: { minerals_max: 500, gas_max: 7 } };
    expect(ids(custom)).toHaveLength(3);
    expect(pickable(missions, custom, "standard").map((card) => card.id)).toEqual([
      "supply_drop",
      "frontlines",
    ]);
  });

  it("finds the scale of the cards already chosen", () => {
    expect(chosenScale(missions, ["supply_drop_skirmish"])).toBe("skirmish");
    expect(chosenScale(missions, [])).toBeNull();
    // List order decides, not catalog order.
    expect(chosenScale(missions, ["supply_drop_skirmish", "supply_drop"])).toBe("skirmish");
  });

  it("shows chosen cards even when the scale hides them, so they can be taken back", () => {
    const custom: Limits = { custom: { minerals_max: 500, gas_max: 7 } };
    const ids = shown(missions, custom, "standard", ["supply_drop_skirmish"]).map((c) => c.id);
    expect(ids).toEqual(["supply_drop", "frontlines", "supply_drop_skirmish"]);
  });

  it("repairs a mixed Custom draft to the scale of the first card kept, in list order", () => {
    const custom: Limits = { custom: { minerals_max: 500, gas_max: 7 } };
    const out = repairedCards(["supply_drop_skirmish", "supply_drop"], missions, [], [], custom);
    expect(out.mission_cards).toEqual(["supply_drop_skirmish"]);
  });

  it("drops chosen cards of another scale when the limits change", () => {
    const chosen = ["supply_drop", "supply_drop_skirmish"];
    expect(keptCards(chosen, missions, { scale: "standard" })).toEqual(["supply_drop"]);
    expect(keptCards(chosen, missions, { custom: { minerals_max: 1, gas_max: 0 } })).toEqual(
      chosen,
    );
  });

  it("picks 2 cards, takes one back, and refuses a third", () => {
    expect(toggleCard([], "a")).toEqual(["a"]);
    expect(toggleCard(["a"], "b")).toEqual(["a", "b"]);
    expect(toggleCard(["a", "b"], "c")).toEqual(["a", "b"]);
    expect(toggleCard(["a", "b"], "a")).toEqual(["b"]);
  });
});

describe("Custom Vespene Gas", () => {
  it("follows a tenth of the Minerals until the player sets it", () => {
    const followed = withMinerals({ minerals_max: 1000, gas_max: 100 }, 1555);
    expect(followed).toEqual({ minerals_max: 1555, gas_max: 155 });
    expect(withMinerals({ minerals_max: 1000, gas_max: 80 }, 3000)).toEqual({
      minerals_max: 3000,
      gas_max: 80,
    });
  });
});
