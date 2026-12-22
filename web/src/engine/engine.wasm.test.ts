/// <reference types="node" />
// Runs the real engine.wasm (`zig build` writes it), so these are the numbers the Zig tests pin.
import { readFile } from "node:fs/promises";
import { beforeAll, expect, test } from "vitest";
import { devGameView } from "../fixtures/dev-game-view";
import fixture from "../fixtures/game_view.json";
import type {
  EngineExports,
  GameView,
  List,
  ListTotalsInput,
  ListUnit,
  TableSettings,
  ValidateListInput,
} from "../gen/engine";
import { scale_limits } from "../ui/values";
import { customStart } from "./custom-start";
import { type Engine, engineFrom } from "./engine";
import { engineVersionOf } from "./rules-version";

let exports: EngineExports;
let engine: Engine;
beforeAll(async () => {
  const bytes = await readFile(new URL("../../../zig-out/bin/engine.wasm", import.meta.url));
  const { instance } = await WebAssembly.instantiate(bytes, {});
  exports = instance.exports as unknown as EngineExports;
  engine = engineFrom(exports);
});

const standard: TableSettings = { scale: "standard" };
const view = fixture as unknown as GameView;

const unit = (profile: string, models: number): ListUnit =>
  ({ profile, models, upgrades: [] }) as ListUnit;

// Rulebook 9.1 Army Building Example, as in lists.zig.
const example: ListTotalsInput = {
  rules_version: "v2026_12",
  table_settings: standard,
  tactical_cards: [
    "barracks",
    "barracks_proxy",
    "factory",
    "orbital_command",
    "academy",
    "engineering_bay",
  ],
  creep_card: null,
  virus_card: null,
  units: [
    unit("marine", 9),
    unit("marine", 9),
    unit("marine", 6),
    unit("marauder", 4),
    unit("marauder", 2),
    unit("jim_raynor", 1),
    unit("medic", 3),
    unit("medic", 3),
    unit("goliath", 1),
  ],
};

test("listTotals prices the rulebook example without a Faction Card", () => {
  const result = engine.listTotals(example);
  if (!("ok" in result)) throw new Error(result.failure);
  expect(result.ok).toMatchObject({
    minerals_spent: 1760,
    minerals_max: 2000,
    gas_spent: 195,
    gas_max: 200,
    supply: 13,
  });
  expect(result.ok.units).toHaveLength(9);
});

test("tableLimits: a scale and Custom", () => {
  expect(engine.tableLimits({ scale: "skirmish" })).toEqual({
    ok: { minerals_max: 1000, gas_max: 100 },
  });
  expect(engine.tableLimits({ custom: { minerals_max: 3000, gas_max: 40 } })).toEqual({
    ok: { minerals_max: 3000, gas_max: 40 },
  });
});

test("the lobby's label limits are the engine's", () => {
  for (const scale of ["skirmish", "standard"] as const) {
    expect(engine.tableLimits({ scale })).toEqual({ ok: scale_limits[scale] });
    expect(customStart({ scale }, engine)).toEqual(scale_limits[scale]);
  }
});

test("the engine accepts the version its shipped Content Data names", async () => {
  const path = new URL("../../public/data/data-2026.12.0.json", import.meta.url);
  const { rules_version } = JSON.parse(await readFile(path, "utf8")) as { rules_version: string };
  const result = engine.listTotals({ ...example, rules_version: engineVersionOf(rules_version) });
  expect(result).toHaveProperty("ok");
});

const empty: List = {
  faction_card: "terran_armed_forces",
  tactical_cards: [],
  creep_card: null,
  virus_card: null,
  units: [],
  mission_cards: [],
  deployment_cards: [],
};
const empty_input: ValidateListInput = {
  list: empty,
  rules_version: "v2026_12",
  table_settings: standard,
};

test("validateList gives one message per violation, in the engine's words", () => {
  const result = engine.validateList(empty_input);
  if (!("ok" in result)) throw new Error(result.failure);
  const { report, messages } = result.ok;
  expect(report.violations.length).toBeGreaterThan(0);
  expect(messages).toHaveLength(report.violations.length);
  expect(messages.every((message) => message.length > 0)).toBe(true);
});

test("supply on the fixture view: no Mission is an unlimited Pool", () => {
  const result = engine.supply(view);
  if (!("ok" in result)) throw new Error(result.failure);
  expect(result.ok.pool).toBeNull();
  expect(result.ok.units.map((entry) => entry.unit)).toEqual(view.units.map((u) => u.id));
  expect(result.ok.players.map((player) => player.available)).toEqual([null, null]);
});

test("supply with a Mission has a Pool and what each side has left", () => {
  const result = engine.supply({ ...view, mission: "frontlines" });
  if (!("ok" in result)) throw new Error(result.failure);
  const { pool, players } = result.ok;
  expect(pool).toBe(6);
  for (const player of players) expect(player.available).toBe(6 - player.fielded);
});

test("a bad view is a failure, not a throw", () => {
  const result = engine.supply({ ...view, units: [view.units[0], view.units[0]] } as GameView);
  expect(result).toEqual({ failure: expect.any(String) });
});

test("memory is bounded: 1000 calls grow nothing after warm-up", () => {
  for (let i = 0; i < 10; i++) engine.validateList(empty_input);
  const before = exports.memory.buffer.byteLength;
  for (let i = 0; i < 1000; i++) engine.validateList(empty_input);
  expect(exports.memory.buffer.byteLength).toBe(before);
});

test("the map builder's calls answer on an empty battlefield", () => {
  const map = { width: 5400, height: 3600, terrain: [] };
  expect(engine.checkBattlefield(map)).toEqual({ ok: { problems: [] } });
  const circle = { centre: { x: 500, y: 500 }, radius: 63, half_spine: 0, facing: 0, cross: false };
  const base = { circle, size: 1, flying: false };
  const point = { ...base, footing: null };
  const sight = engine.lineOfSight({ map, a: point, b: point });
  expect(sight).toMatchObject({ ok: { visible: true } });
  expect(engine.clearanceObstacles(map)).toMatchObject({ ok: { walls: [] } });
});

function okOf<T>(result: { ok: T } | { failure: string }): T {
  if ("failure" in result) throw new Error(result.failure);
  return result.ok;
}

test("the board's queries answer on the fixture", () => {
  const reach = {
    unit: 1,
    leader: 0,
    distance: null,
    facing: null,
    ability: null,
    close_ranks: false,
    charge_targets: [],
  };
  const shading = okOf(engine.moveReach(view, reach));
  expect(shading.cells).toHaveLength(shading.columns * shading.rows);
  expect(shading.cells).toContain("#");
  const move = {
    kind: "move" as const,
    unit: 1,
    leader: 0,
    distance: null,
    facing: null,
    to: { x: 900, y: 1500 },
    waypoints: null,
    charge_targets: [],
    ability: null,
  };
  const preview = okOf(engine.previewMove(view, move, []));
  expect(preview.check.problem).toBeNull();
  expect(preview.spots).toHaveLength(2);
  expect(preview.spots.every((spot) => spot.at !== null)).toBe(true);
  // No Model is lost, so a hand placement is not checked.
  expect(preview.followers_check).toBeNull();
  expect(preview.snapped).toBeNull();
  const follower = preview.spots[0]?.model ?? 0;
  const around = okOf(engine.followerReach(view, move, [], follower));
  expect(around.cells).toHaveLength(around.columns * around.rows);
  expect(around.cells).toContain("#");
  const tidied = okOf(engine.autoCoherency(view, move, []));
  expect(tidied).toEqual({ spots: preview.spots, in_coherency: true });
  expect(okOf(engine.measure(view, 1, 2)).engaged).toBe(false);
  const sight = okOf(engine.visibleModelsAll(view, 1));
  expect(sight.map((target) => target.unit)).toEqual([2]);
  expect(sight[0]?.seen).toHaveLength(3);
});

test("applyEvents with no events is the view and its State hash", () => {
  const applied = okOf(engine.applyEvents(view, []));
  expect(applied.view).toEqual(okOf(engine.applyEvents(applied.view, [])).view);
  expect(applied.hash).toMatch(/^[0-9a-f]{16}$/);
});

test("views past the held limit are dropped, and memory stays bounded", () => {
  const ask = () => okOf(engine.supply({ ...view })).pool;
  for (let i = 0; i < 20; i++) ask();
  const before = exports.memory.buffer.byteLength;
  for (let i = 0; i < 200; i++) expect(ask()).toBeNull();
  expect(exports.memory.buffer.byteLength).toBe(before);
});

test("legalActions on the fixture: the player to activate moves, the other cannot", () => {
  expect(engine.legalActions(view, 1)).toEqual({ ok: ["move", "hold"] });
  expect(engine.legalActions(view, 2)).toEqual({ ok: [] });
});

// A failed Disengage (R-063): the engine says staying fails only when no end is in reach.
test("a boxed-in Leading Model has no reach, and staying is a failed Disengage", () => {
  const [own, enemy] = view.units as [GameView["units"][number], GameView["units"][number]];
  const model = (x: number, y: number, radius: number) => ({
    position: { x, y },
    base: { circle: { radius } },
    facing: 0,
    damage: 0,
  });
  // Close enough that no spot against the map edge clears Engagement Range.
  const wall = Array.from({ length: 8 }, (_, at) => model(240, 63 + at * 130, 63));
  const units = [
    { ...own, models: [model(63, 63, 49)] },
    { ...enemy, models: wall },
  ];
  const boxed: GameView = { ...view, units };
  const reach = engine.moveReach(boxed, {
    unit: own.id,
    leader: 0,
    ability: null,
    close_ranks: false,
    charge_targets: [],
    distance: null,
    facing: null,
  });
  expect(reach).toHaveProperty("ok");
  expect("ok" in reach && reach.ok.cells.includes("#")).toBe(false);
  const to = { x: 63, y: 63 };
  const rest = { waypoints: null, distance: null, facing: null, charge_targets: [], ability: null };
  const stay = { kind: "disengage" as const, unit: own.id, leader: 0, to, ...rest };
  const preview = engine.previewMove(boxed, stay, []);
  expect(preview).toMatchObject({ ok: { check: { problem: "disengage_fails" }, spots: [] } });
  // As a Move, staying Engaged is only an illegal end.
  const moved = engine.checkMove(boxed, { ...stay, kind: "move" });
  expect(moved).toMatchObject({ ok: { problem: "end_illegal" } });
});

test("unitWeapons on the fixture: the Marines' slots, by index", () => {
  const found = engine.unitWeapons(view, 1);
  expect("ok" in found && found.ok[0]).toMatchObject({ weapon: "c_14_rifle", upgrade: null });
  expect(engine.unitWeapons(view, 99)).toEqual({ failure: "There is no such Unit." });
});

test("the ability queries answer on the fixture", () => {
  const aim = { unit: 1, owner: { unit: 1 }, ability: "orders" as const, option: 0 };
  const shading = okOf(engine.pointTargets(view, { ...aim, targets: [], facings: [] }));
  expect(shading.cells).toHaveLength(shading.columns * shading.rows);
  expect(engine.freeEdges(view, 1)).toHaveProperty("ok");
  expect(engine.casualtyChoices(view, [])).toHaveProperty("failure");
  expect(engine.usableAbilities(view, 1)).toHaveProperty("ok");
  expect(engine.eligibleReactions(view, 1, { unspecified: {} })).toEqual({ ok: [] });
});

test("the developer test board's view is one the engine reads: supply and a Move answer", () => {
  expect(engine.supply(devGameView)).toHaveProperty("ok");
  const move = {
    kind: "move" as const,
    unit: 1,
    leader: 0,
    to: { x: 700, y: 1500 },
    waypoints: null,
    distance: null,
    charge_targets: [],
    ability: null,
    facing: null,
  };
  expect(okOf(engine.checkMove(devGameView, move)).problem).toBeNull();
});
