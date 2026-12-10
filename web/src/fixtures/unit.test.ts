import { describe, expect, it } from "vitest";
import fixture from "./game_view.json";
import { fixtureUnit } from "./unit";

describe("fixtureUnit", () => {
  it("gives every fixture Unit statuses and every Model a facing", () => {
    for (const raw of fixture.units) {
      const unit = fixtureUnit(raw as Parameters<typeof fixtureUnit>[0]);
      expect(unit.statuses.burrowed).toBe(false);
      expect(unit.statuses_own).toBeDefined();
      expect(unit.models.every((model) => typeof model.facing === "number")).toBe(true);
    }
  });
});
