import { expect, test } from "vitest";
import type {
  Battlefield,
  EngineExports,
  GameView,
  LineOfSightInput,
  ListTotalsInput,
  TableSettings,
} from "../gen/engine";
import { battlefieldOf, EngineError, engineFrom } from "./engine";

/** A real memory with a bump allocator that remembers every alloc and free. */
function fakeExports(respond: (request: string) => string | 0, options: { grow?: boolean } = {}) {
  const memory = new WebAssembly.Memory({ initial: 1 });
  const alloced = new Map<number, number>();
  const freed: [number, number][] = [];
  let next = 16;
  const alloc = (len: number) => {
    const ptr = next;
    next += len;
    alloced.set(ptr, len);
    return ptr;
  };
  const answer = (ptr: number, len: number) => {
    const request = new TextDecoder().decode(new Uint8Array(memory.buffer, ptr, len));
    const reply = respond(request);
    if (reply === 0) return 0;
    const bytes = new TextEncoder().encode(reply);
    const out = alloc(4 + bytes.length);
    // A call may grow the memory, which detaches the old buffer.
    if (options.grow) memory.grow(1);
    new DataView(memory.buffer).setUint32(out, bytes.length, true);
    new Uint8Array(memory.buffer, out + 4, bytes.length).set(bytes);
    return out;
  };
  const exports = {
    memory,
    alloc,
    free: (ptr: number, len: number) => freed.push([ptr, len]),
    validateList: answer,
    listTotals: answer,
    tableLimits: answer,
    supply: answer,
    checkBattlefield: answer,
    lineOfSight: answer,
    clearanceObstacles: answer,
    moveReach: answer,
    checkMove: answer,
    checkDeploy: answer,
    placeFollowers: answer,
    checkFollowers: answer,
    tokenBase: answer,
    visibleModels: answer,
    measure: answer,
    legalActions: answer,
    unitWeapons: answer,
    validTargets: answer,
    chargeTargets: answer,
    usableAbilities: answer,
    eligibleReactions: answer,
  } as unknown as EngineExports;
  return { exports, alloced, freed };
}

const settings: TableSettings = { scale: "standard" };

/** Every buffer from `alloc` went back to `free` with the length it was given. */
function expectAllFreed(fake: ReturnType<typeof fakeExports>) {
  expect(fake.freed.length).toBe(fake.alloced.size);
  for (const [ptr, len] of fake.freed) expect(fake.alloced.get(ptr)).toBe(len);
}

test("an ok result is parsed, and both buffers are freed", () => {
  const fake = fakeExports(() => '{"ok":{"minerals_max":2000,"gas_max":200}}');
  const result = engineFrom(fake.exports).tableLimits(settings);
  expect(result).toEqual({ ok: { minerals_max: 2000, gas_max: 200 } });
  expect(fake.alloced.size).toBe(2);
  expectAllFreed(fake);
});

test("the input is the JSON of the argument", () => {
  const seen: string[] = [];
  const fake = fakeExports((request) => {
    seen.push(request);
    return '{"ok":{}}';
  });
  engineFrom(fake.exports).tableLimits({ custom: { minerals_max: 1, gas_max: 2 } });
  expect(seen).toEqual(['{"custom":{"minerals_max":1,"gas_max":2}}']);
});

test("a failure is returned, not thrown", () => {
  const fake = fakeExports(() => '{"failure":"There is no such Unit."}');
  const input = {} as ListTotalsInput;
  expect(engineFrom(fake.exports).listTotals(input)).toEqual({
    failure: "There is no such Unit.",
  });
  expectAllFreed(fake);
});

test("memory that grows during the call does not break the result", () => {
  const fake = fakeExports(() => '{"ok":{"minerals_max":1,"gas_max":2}}', { grow: true });
  const before = fake.exports.memory.buffer.byteLength;
  expect(engineFrom(fake.exports).tableLimits(settings)).toEqual({
    ok: { minerals_max: 1, gas_max: 2 },
  });
  expect(fake.exports.memory.buffer.byteLength).toBeGreaterThan(before);
  expectAllFreed(fake);
});

test("a 0 return is out of memory and throws, freeing the input", () => {
  const fake = fakeExports(() => 0);
  expect(() => engineFrom(fake.exports).tableLimits(settings)).toThrow(EngineError);
  expectAllFreed(fake);
});

test("a result that is not JSON throws, and both buffers are still freed", () => {
  const fake = fakeExports(() => "{oops");
  expect(() => engineFrom(fake.exports).tableLimits(settings)).toThrow();
  expect(fake.alloced.size).toBe(2);
  expectAllFreed(fake);
});

test.each([
  ["a number", "3"],
  ["null", "null"],
  ["neither ok nor failure", '{"nothing":1}'],
  ["both ok and failure", '{"ok":1,"failure":"x"}'],
  ["a failure that is not text", '{"failure":4}'],
])("a result with no shape (%s) throws", (_name, reply) => {
  const fake = fakeExports(() => reply);
  expect(() => engineFrom(fake.exports).tableLimits(settings)).toThrow(EngineError);
  expectAllFreed(fake);
});

test("a result longer than memory throws instead of reading past it", () => {
  const fake = fakeExports(() => '{"ok":1}');
  const exports = fake.exports;
  const lying = (ptr: number, len: number) => {
    const out = exports.tableLimits(ptr, len);
    new DataView(exports.memory.buffer).setUint32(out, 1 << 30, true);
    return out;
  };
  const engine = engineFrom({ ...exports, tableLimits: lying });
  expect(() => engine.tableLimits(settings)).toThrow(EngineError);
});

const map: Battlefield = { width: 5400, height: 3600, terrain: [] };

test("lineOfSight passes both viewpoints", () => {
  const inputs: unknown[] = [];
  const fake = fakeExports((request) => {
    inputs.push(JSON.parse(request));
    return '{"failure":"That is outside the battlefield."}';
  });
  const circle = { centre: { x: 1, y: 2 }, radius: 1, half_spine: 0, facing: 0, cross: false };
  const point = { circle, size: 1, flying: false };
  const input: LineOfSightInput = {
    map,
    a: { ...point, footing: null },
    b: { ...point, footing: null },
  };
  const result = engineFrom(fake.exports).lineOfSight(input);
  expect(result).toEqual({ failure: "That is outside the battlefield." });
  expect(inputs).toEqual([input]);
  expectAllFreed(fake);
});

test("checkBattlefield sends the map without fields the engine refuses", () => {
  const inputs: unknown[] = [];
  const fake = fakeExports((request) => {
    inputs.push(JSON.parse(request));
    return '{"ok":{"problem":null}}';
  });
  const with_art = { ...map, art: "rock" } as unknown as Battlefield;
  expect(engineFrom(fake.exports).checkBattlefield(with_art)).toEqual({ ok: { problem: null } });
  expect(inputs).toEqual([{ map }]);
});

test("battlefieldOf keeps only the fields the engine reads", () => {
  const piece = {
    footprint: [{ x: 0, y: 0 }],
    size: 2,
    kind: "wall" as const,
    on: null,
    access_points: [],
    group: null,
  };
  const with_art = { width: 1, height: 2, terrain: [{ ...piece, art: "rock" }], title: "x" };
  const trimmed = battlefieldOf(with_art as unknown as Battlefield);
  expect(trimmed).toEqual({ width: 1, height: 2, terrain: [piece] });
  expect(Object.keys(trimmed.terrain[0] ?? {})).not.toContain("art");
});

test("the board's queries send the view with their argument", () => {
  const inputs: unknown[] = [];
  const fake = fakeExports((request) => {
    inputs.push(JSON.parse(request));
    return '{"ok":7}';
  });
  const engine = engineFrom(fake.exports);
  const view = { round: 1 } as unknown as GameView;
  const reach = { unit: 1, leader: 0, distance: null, facing: null };
  const move = { ...reach, to: { x: 1, y: 2 }, waypoints: null, charge_targets: [], ability: null };
  const results = [
    engine.moveReach(view, reach),
    engine.checkMove(view, move),
    engine.placeFollowers(view, move),
    engine.checkFollowers(view, move, [{ x: 3, y: 4 }]),
    engine.checkFollowers(view, move, [{ x: 3, y: 4 }], [5]),
    engine.visibleModels(view, 1, 2),
    engine.measure(view, 2, 1),
    engine.tokenBase("force_wall"),
  ];
  expect(results).toEqual(Array(8).fill({ ok: 7 }));
  expect(inputs).toEqual([
    { view, reach },
    { view, move },
    { view, move },
    { view, move, followers: [{ x: 3, y: 4 }], follower_facings: [] },
    { view, move, followers: [{ x: 3, y: 4 }], follower_facings: [5] },
    { view, a: 1, b: 2 },
    { view, a: 2, b: 1 },
    { kind: "force_wall" },
  ]);
  expectAllFreed(fake);
});

test("legalActions sends the view and the Unit", () => {
  const seen: string[] = [];
  const fake = fakeExports((request) => {
    seen.push(request);
    return '{"ok":["hold"]}';
  });
  const view = { round: 1 } as unknown as GameView;
  expect(engineFrom(fake.exports).legalActions(view, 4)).toEqual({ ok: ["hold"] });
  expect(seen).toEqual(['{"view":{"round":1},"unit":4}']);
  expectAllFreed(fake);
});

test("the attack queries send the view, the Unit and the weapon slot", () => {
  const seen: string[] = [];
  const fake = fakeExports((request) => {
    seen.push(request);
    return '{"ok":[]}';
  });
  const engine = engineFrom(fake.exports);
  const view = { round: 1 } as unknown as GameView;
  engine.unitWeapons(view, 4);
  engine.validTargets(view, 4, 1);
  engine.chargeTargets(view, 4);
  expect(seen).toEqual([
    '{"view":{"round":1},"unit":4}',
    '{"view":{"round":1},"unit":4,"weapon":1}',
    '{"view":{"round":1},"unit":4}',
  ]);
  expectAllFreed(fake);
});

test("the ability queries pass their question on", () => {
  const seen: string[] = [];
  const fake = fakeExports((input) => {
    seen.push(input);
    return '{"ok":[]}';
  });
  const engine = engineFrom(fake.exports);
  const view = { round: 1 } as never;
  engine.usableAbilities(view, 4);
  engine.eligibleReactions(view, 1, { unspecified: {} });
  expect(seen).toEqual([
    '{"view":{"round":1},"unit":4}',
    '{"view":{"round":1},"player":1,"trigger":{"unspecified":{}}}',
  ]);
  expectAllFreed(fake);
});
