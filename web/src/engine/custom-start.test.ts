import { expect, test } from "vitest";
import { customStart } from "./custom-start";
import type { Engine } from "./engine";

const answering = (answer: unknown) => ({ tableLimits: () => answer }) as unknown as Engine;

test("Custom limits start where they are", () => {
  const own = { minerals_max: 500, gas_max: 7 };
  expect(customStart({ custom: own }, null)).toBe(own);
});

test("a scale's limits are the engine's answer", () => {
  const limits = { minerals_max: 1000, gas_max: 100 };
  expect(customStart({ scale: "skirmish" }, answering({ ok: limits }))).toBe(limits);
});

test("there is no start before the engine has loaded, or if it refuses", () => {
  expect(customStart({ scale: "skirmish" }, null)).toBeNull();
  expect(customStart({ scale: "skirmish" }, answering({ failure: "no" }))).toBeNull();
});
