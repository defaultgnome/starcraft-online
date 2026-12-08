import { expect, test } from "vitest";
import type { Settings } from "../gen/api";
import { adoptServerSettings } from "./settings-sync";

const s = (volume: number) => ({ volume }) as unknown as Settings;

test("a server value that differs from the last sent one is adopted when nothing is unsent", () => {
  expect(adoptServerSettings({ server: s(2), last_sent: s(1), unsent: false })).toBe(true);
  expect(adoptServerSettings({ server: s(2), last_sent: null, unsent: false })).toBe(true);
});

test("the reply to our own write is not adopted: a newer local change would be lost", () => {
  expect(adoptServerSettings({ server: s(1), last_sent: s(1), unsent: false })).toBe(false);
});

test("nothing is adopted while a local change is unsent or in flight", () => {
  expect(adoptServerSettings({ server: s(2), last_sent: s(1), unsent: true })).toBe(false);
});
