import { expect, test } from "vitest";
import { byId, nameOf, parseId } from "./ids";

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

test("byId finds by id; nameOf gives its name", () => {
  const cards = [
    { id: "a", name: "Alpha" },
    { id: "b", name: "Beta" },
  ];
  expect(byId(cards, "b")).toBe(cards[1]);
  expect(byId(cards, "z")).toBeUndefined();
  expect(byId(cards, null)).toBeUndefined();
  expect(nameOf(cards, "a")).toBe("Alpha");
  expect(nameOf(cards, undefined)).toBeUndefined();
});
