import { expect, it } from "vitest";
import { createRotation } from "./rotation.ts";

const marine = { key: "marine.select", urls: ["a", "b", "c"] };

it("plays every clip once before any repeats", () => {
  const next = createRotation();
  expect([1, 2, 3, 4].map(() => next(marine))).toEqual(["a", "b", "c", "a"]);
});

it("keeps one place a key, whoever asks", () => {
  const next = createRotation();
  expect(next(marine)).toBe("a");
  expect(next({ key: "marine.death", urls: ["d", "e"] })).toBe("d");
  // The other seat's Marine says the next one, not the first again.
  expect(next(marine)).toBe("b");
});
