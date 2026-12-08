import { expect, it } from "vitest";
import type { ActionKind } from "../../gen/engine";
import { action_labels, isBuilt } from "./action-words";

it("names every Action, and plays all but abilities and Close Ranks", () => {
  const kinds = Object.keys(action_labels) as ActionKind[];
  expect(kinds.filter((kind) => !isBuilt(kind))).toEqual(["close_ranks", "ability"]);
  expect(action_labels.close_combat_attack).toBe("Close Combat Attack");
});
