import { expect, test, vi } from "vitest";
import type { Engine } from "../engine/engine";
import type { GameView } from "../gen/engine";
import { supplyReport } from "./supply-report";

const view = {} as GameView;
const answering = (answer: unknown) => ({ supply: () => answer }) as unknown as Engine;

test("there is no report before the engine has loaded", () => {
  expect(supplyReport(null, view)).toBeNull();
});

test("an ok report is passed on", () => {
  const report = { pool: 6, players: [], units: [] };
  expect(supplyReport(answering({ ok: report }), view)).toBe(report);
});

test("a refused view is unknown, with one console warning however often it is asked", () => {
  const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
  const refusing = answering({ failure: "There is no such Unit." });
  expect(supplyReport(refusing, view)).toBeNull();
  expect(supplyReport(refusing, view)).toBeNull();
  expect(warn).toHaveBeenCalledTimes(1);
  expect(warn.mock.calls[0]?.[0]).toContain("There is no such Unit.");
  warn.mockRestore();
});
