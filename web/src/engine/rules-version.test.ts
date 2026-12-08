import { expect, test } from "vitest";
import { engineVersionOf } from "./rules-version";

test("a release label names the engine's version", () => {
  expect(engineVersionOf("2026.12.0")).toBe("v2026_12");
});

test("a label the build does not know throws", () => {
  for (const label of ["", "v2026_12", "2026.12", "toString", "__proto__"]) {
    expect(() => engineVersionOf(label)).toThrow("does not know version");
  }
});
