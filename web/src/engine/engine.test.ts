import { expect, test } from "vitest";
import type {
  Battlefield,
  EngineExports,
  GameView,
  LineOfSightInput,
  ListTotalsInput,
  TableSettings,
} from "../gen/engine";
import { battlefieldOf, EngineError, engineFrom, views_held_max } from "./engine";

/**
 * A real memory with a bump allocator that remembers every alloc and free. `setView` hands out
 * handles 1, 2, ... and records the views it was sent; `dropView` records what it dropped.
 */
function fakeExports(
  respond: (request: string) => string | 0,
  options: { grow?: boolean; refuse_views?: boolean } = {},
) {
  const memory = new WebAssembly.Memory({ initial: 1 });
  const alloced = new Map<number, number>();
  const freed: [number, number][] = [];
  const set: string[] = [];
  const dropped: number[] = [];
  let next = 16;
  const alloc = (len: number) => {
    const ptr = next;
    next += len;
    alloced.set(ptr, len);
    return ptr;
  };
  const replying = (reply: (request: string) => string | 0) => (ptr: number, len: number) => {
    const request = new TextDecoder().decode(new Uint8Array(memory.buffer, ptr, len));
    const json = reply(request);
    if (json === 0) return 0;
    const bytes = new TextEncoder().encode(json);
    const out = alloc(4 + bytes.length);
    // A call may grow the memory, which detaches the old buffer.
    if (options.grow) memory.grow(1);
    new DataView(memory.buffer).setUint32(out, bytes.length, true);
    new Uint8Array(memory.buffer, out + 4, bytes.length).set(bytes);
    return out;
  };
  const answer = replying(respond);
  const exports = {
    memory,
    alloc,
    free: (ptr: number, len: number) => freed.push([ptr, len]),
    setView: replying((view) =>
      options.refuse_views ? '{"failure":"No."}' : `{"ok":${set.push(view)}}`,
    ),
    dropView: (handle: number) => dropped.push(handle),
    applyEvents: answer,
    validateList: answer,
    listTotals: answer,
    tableLimits: answer,
    supply: answer,
    checkBattlefield: answer,
    lineOfSight: answer,
    clearanceObstacles: answer,
    moveReach: answer,
    deployReach: answer,
    previewMove: answer,
    followerReach: answer,
    autoCoherency: answer,
    checkDeploy: answer,
    deployWays: answer,
    pointTargets: answer,
    abilityTargets: answer,
    abilityDue: answer,
    freeEdges: answer,
    casualtyChoices: answer,
    visibleModelsAll: answer,
    tokenBase: answer,
    measure: answer,
    legalActions: answer,
    unitWeapons: answer,
    validTargets: answer,
    chargeOptions: answer,
    usableAbilities: answer,
    eligibleReactions: answer,
    triggerNamed: answer,
  } as unknown as EngineExports;
  return { exports, alloced, freed, set, dropped };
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

test("a board_full result is a failure with its code, through the real mapping", () => {
  const fake = fakeExports(() => '{"board_full":"There are too many Units."}');
  expect(engineFrom(fake.exports).tableLimits(settings)).toEqual({
    failure: "There are too many Units.",
    code: "board_full",
  });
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
    return '{"ok":{"problems":[]}}';
  });
  const with_art = { ...map, art: "rock" } as unknown as Battlefield;
  expect(engineFrom(fake.exports).checkBattlefield(with_art)).toEqual({ ok: { problems: [] } });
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

test("the board's queries send the view's handle with their argument", () => {
  const inputs: unknown[] = [];
  const fake = fakeExports((request) => {
    inputs.push(JSON.parse(request));
    return '{"ok":7}';
  });
  const engine = engineFrom(fake.exports);
  const view = { round: 1 } as unknown as GameView;
  const reach = {
    unit: 1,
    leader: 0,
    distance: null,
    facing: null,
    ability: null,
    close_ranks: false,
    charge_targets: [],
  };
  const rest = { waypoints: null, charge_targets: [], ability: null };
  const move = { kind: "move" as const, ...reach, to: { x: 1, y: 2 }, ...rest };
  const placed = [{ model: 1, at: { x: 3, y: 4 } }];
  const results = [
    engine.moveReach(view, reach),
    engine.previewMove(view, move, placed),
    engine.followerReach(view, move, placed, 2),
    engine.autoCoherency(view, move, placed, { via: { entry_edge: {} }, from: { x: 5, y: 6 } }),
    engine.deployReach(view, { unit: 3, via: { entry_edge: {} }, leader: 0, facing: null }),
    engine.visibleModelsAll(view, 1),
    engine.measure(view, 2, 1),
    engine.applyEvents(view, []),
    engine.tokenBase("force_wall"),
  ];
  expect(results).toEqual(Array(9).fill({ ok: 7 }));
  expect(fake.set).toEqual(['{"round":1}']);
  expect(inputs).toEqual([
    { view: 1, reach },
    { view: 1, move, placed, deploy: null },
    { view: 1, move, placed, model: 2, deploy: null },
    { view: 1, move, placed, deploy: { via: { entry_edge: {} }, from: { x: 5, y: 6 } } },
    { view: 1, reach: { unit: 3, via: { entry_edge: {} }, leader: 0, facing: null } },
    { view: 1, unit: 1 },
    { view: 1, a: 2, b: 1 },
    { view: 1, events: [] },
    { kind: "force_wall" },
  ]);
  expectAllFreed(fake);
});

test("legalActions sends the view's handle and the Unit", () => {
  const seen: string[] = [];
  const fake = fakeExports((request) => {
    seen.push(request);
    return '{"ok":["hold"]}';
  });
  const view = { round: 1 } as unknown as GameView;
  expect(engineFrom(fake.exports).legalActions(view, 4)).toEqual({ ok: ["hold"] });
  expect(seen).toEqual(['{"view":1,"unit":4}']);
  expectAllFreed(fake);
});

test("the attack queries send the view's handle, the Unit and the weapon slot", () => {
  const seen: string[] = [];
  const fake = fakeExports((request) => {
    seen.push(request);
    return '{"ok":[]}';
  });
  const engine = engineFrom(fake.exports);
  const view = { round: 1 } as unknown as GameView;
  engine.unitWeapons(view, 4);
  engine.validTargets(view, 4, 1);
  engine.chargeOptions(view, 4, [8]);
  expect(seen).toEqual([
    '{"view":1,"unit":4}',
    '{"view":1,"unit":4,"weapon":1}',
    '{"view":1,"unit":4,"targets":[8]}',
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
    '{"view":1,"unit":4}',
    '{"view":1,"player":1,"trigger":{"unspecified":{}}}',
  ]);
  expectAllFreed(fake);
});

test("a view is sent once, and the least recently asked about is dropped past the limit", () => {
  const fake = fakeExports(() => '{"ok":null}');
  const engine = engineFrom(fake.exports);
  const views = Array.from({ length: views_held_max + 1 }, (_, round) => ({ round }) as GameView);
  for (const view of views.slice(0, views_held_max)) engine.supply(view);
  engine.supply(views[0] as GameView);
  expect(fake.set).toHaveLength(views_held_max);
  expect(fake.dropped).toEqual([]);
  // views[1] is now the least recently asked about.
  engine.supply(views[views_held_max] as GameView);
  expect(fake.dropped).toEqual([2]);
  engine.supply(views[1] as GameView);
  expect(fake.dropped).toEqual([2, 3]);
  expect(fake.set).toHaveLength(views_held_max + 2);
  expect(fake.set.at(-1)).toBe('{"round":1}');
  expectAllFreed(fake);
});

test("a view the engine refuses is a failure, and nothing is asked", () => {
  const asked: string[] = [];
  const fake = fakeExports(
    (request) => {
      asked.push(request);
      return '{"ok":1}';
    },
    { refuse_views: true },
  );
  const engine = engineFrom(fake.exports);
  expect(engine.supply({ round: 1 } as unknown as GameView)).toEqual({ failure: "No." });
  expect(asked).toEqual([]);
  expectAllFreed(fake);
});
