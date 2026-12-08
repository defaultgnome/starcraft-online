import { expect, test } from "vitest";
import { engineVersionOf } from "./rules-version";

test("a release label names the engine's version", () => {
  expect(engineVersionOf("2026.12.0")).toBe("v2026_12");
  expect(engineVersionOf("2027.1.3")).toBe("v2027_1");
});

test("a label of another shape names none", () => {
  for (const label of ["", "v2026_12", "2026.12", "x/../1.2.3", "2026.12.0-rc1"]) {
    expect(engineVersionOf(label)).toBeNull();
  }
});
