import { expect, test } from "vitest";
import { seatOf } from "./board-palette";

test("a chosen colour wins; without one, seat 1 is red", () => {
  expect(seatOf("red", 0)).toBe("red");
  expect(seatOf("blue", 1)).toBe("own");
  expect(seatOf(null, 1)).toBe("red");
  expect(seatOf(null, 0)).toBe("own");
});
