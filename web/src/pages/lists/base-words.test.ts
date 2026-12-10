import { expect, test } from "vitest";
import { baseWords } from "./base-words";

test("a round Base is its diameter", () => {
  expect(baseWords({ base_diameter_mm: 32, base_shape: { round: {} } })).toBe("32 mm");
});

test("an oval Base is its length and width", () => {
  const hydralisk = { base_diameter_mm: 100, base_shape: { oval: { width_mm: 40 } } };
  expect(baseWords(hydralisk)).toBe("100 x 40 mm oval");
});

test("a cross Base is two crossed pills", () => {
  const raven = { base_diameter_mm: 100, base_shape: { cross: { arm_width_mm: 2 } } };
  expect(baseWords(raven)).toBe("two 100 x 2 mm pills, crossed");
});
