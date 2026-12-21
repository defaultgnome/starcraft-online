import { expect, it } from "vitest";
import { action_labels } from "./action-words";

it("names Close Combat Attack and Close Ranks apart", () => {
  expect(action_labels.close_combat_attack).toBe("Close Combat Attack");
  expect(action_labels.close_ranks).toBe("Close Ranks");
});
