import { expect, test } from "vitest";
import { reason } from "./CoherencyWarning";

test("plural: removed only if no legal position, can place by hand", () => {
  const text = reason({ unit: "Marines", count: 2, failed: false } as never);
  expect(text).toContain("removed only if no legal position exists");
  expect(text).toContain("those Models have none");
  expect(text).toContain(
    "Go back to place them yourself or change the move, or go on to remove them.",
  );
});

test("singular: that Model has none, remove it", () => {
  const text = reason({ unit: "Marines", count: 1, failed: false } as never);
  expect(text).toContain("that Model has none");
  expect(text).toContain("Go back to place it yourself or change the move, or go on to remove it.");
});
