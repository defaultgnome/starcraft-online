import { expect, test } from "vitest";
import { reason } from "./CoherencyWarning";

test("pop-up says a Model is removed only if no legal position exists", () => {
  const text = reason({ unit: "Marines", count: 2, failed: false } as never);
  expect(text).toContain("removed only if no legal position exists");
  expect(text).not.toContain("drag");
});
