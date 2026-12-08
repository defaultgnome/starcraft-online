import { expect, test } from "vitest";
import { parseId } from "./ids";

test("only a positive whole number is an id", () => {
  expect(parseId("7")).toBe(7);
  expect(parseId("abc")).toBeNull();
  expect(parseId("")).toBeNull();
  expect(parseId("0")).toBeNull();
  expect(parseId("-3")).toBeNull();
  expect(parseId("1.5")).toBeNull();
  expect(parseId("12abc")).toBeNull();
  expect(parseId("99999999999999999999")).toBeNull();
  expect(parseId(undefined)).toBeNull();
});
