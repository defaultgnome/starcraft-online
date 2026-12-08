import { expect, it } from "vitest";
import type { ActionKind } from "../../gen/engine";
import { action_labels, isBuilt } from "./action-words";

it("names every Action, and plays Deploy, Hold and the paths", () => {
  const kinds = Object.keys(action_labels) as ActionKind[];
  expect(kinds.filter(isBuilt)).toEqual(["deploy", "move", "disengage", "hold", "run"]);
  expect(action_labels.close_combat_attack).toBe("Close Combat Attack");
});
