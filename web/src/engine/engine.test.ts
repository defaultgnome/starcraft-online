import { afterEach, expect, test, vi } from "vitest";
import type { Battlefield, EngineExports, LineOfSightInput } from "../gen/engine";
import { battlefieldOf, engineFrom, loadEngine } from "./engine";

afterEach(() => vi.unstubAllGlobals());

const map: Battlefield = { width: 5400, height: 3600, terrain: [] };

interface Fake {
  exports: EngineExports;
  freed: [number, number][];
  inputs: unknown[];
}

/** Exports over real memory with a bump allocator; `answer` is the canned JSON to return. */
function fake(options: {
  answer: string;
  grow?: boolean;
  allocFails?: boolean;
  callFails?: boolean;
}): Fake {
  const memory = new WebAssembly.Memory({ initial: 1 });
  const freed: [number, number][] = [];
  const inputs: unknown[] = [];
  let next = 16;
  const bump = (len: number): number => {
    const at = next;
    next += len + 8;
    return at;
  };
  const respond = (ptr: number, len: number): number => {
    inputs.push(JSON.parse(new TextDecoder().decode(new Uint8Array(memory.buffer, ptr, len))));
    if (options.callFails) return 0;
    if (options.grow) memory.grow(1);
    const bytes = new TextEncoder().encode(options.answer);
    const out = bump(4 + bytes.length);
    new DataView(memory.buffer).setUint32(out, bytes.length, true);
    new Uint8Array(memory.buffer, out + 4, bytes.length).set(bytes);
    return out;
  };
  const exports: EngineExports = {
    memory,
    alloc: (len: number) => (options.allocFails ? 0 : bump(len)),
    free: (ptr: number, len: number) => {
      freed.push([ptr, len]);
    },
    checkBattlefield: respond,
    lineOfSight: respond,
    clearanceObstacles: respond,
  } as unknown as EngineExports;
  return { exports, freed, inputs };
}

test("a call writes the input, decodes the result and frees both buffers", () => {
  const answer = '{"ok":{"problem":null}}';
  const { exports, freed, inputs } = fake({ answer });
  const result = engineFrom(exports).checkBattlefield(map);
  expect(result).toEqual({ ok: { problem: null } });
  expect(inputs).toEqual([{ map }]);
  const length = new TextEncoder().encode(answer).length;
  const input_length = new TextEncoder().encode(JSON.stringify({ map })).length;
  expect(freed).toHaveLength(2);
  expect(freed[0]?.[1]).toBe(input_length);
  expect(freed[1]?.[1]).toBe(4 + length);
});

test("a result still decodes when the call grew memory", () => {
  const { exports } = fake({ answer: '{"ok":{"problem":null}}', grow: true });
  expect(engineFrom(exports).checkBattlefield(map)).toEqual({ ok: { problem: null } });
});

test("lineOfSight passes both viewpoints", () => {
  const { exports, inputs } = fake({ answer: '{"failure":"That is outside the battlefield."}' });
  const point = { circle: { centre: { x: 1, y: 2 }, radius: 1 }, size: 1, flying: false };
  const input: LineOfSightInput = {
    map,
    a: { ...point, footing: null },
    b: { ...point, footing: null },
  };
  const result = engineFrom(exports).lineOfSight(input);
  expect(result).toEqual({ failure: "That is outside the battlefield." });
  expect(inputs).toEqual([input]);
});

test("a failed alloc is an out of memory error", () => {
  const { exports, freed } = fake({ answer: "{}", allocFails: true });
  expect(() => engineFrom(exports).clearanceObstacles(map)).toThrow(
    "The rules engine ran out of memory.",
  );
  expect(freed).toEqual([]);
});

test("an export that returns 0 is an out of memory error and the input is freed", () => {
  const { exports, freed } = fake({ answer: "{}", callFails: true });
  expect(() => engineFrom(exports).clearanceObstacles(map)).toThrow(
    "The rules engine ran out of memory.",
  );
  expect(freed).toHaveLength(1);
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
  const withArt = { width: 1, height: 2, terrain: [{ ...piece, art: "rock" }], title: "x" };
  const trimmed = battlefieldOf(withArt as unknown as Battlefield);
  expect(trimmed).toEqual({ width: 1, height: 2, terrain: [piece] });
  expect(Object.keys(trimmed.terrain[0] ?? {})).not.toContain("art");
});

test("a failed load is an error, and the next call fetches again", async () => {
  const fetcher = vi.fn(async () => {
    throw new TypeError("fetch failed");
  });
  vi.stubGlobal("fetch", fetcher);
  await expect(loadEngine("/engine.wasm")).rejects.toThrow("Can't load the rules engine.");
  await expect(loadEngine("/engine.wasm")).rejects.toThrow("Can't load the rules engine.");
  expect(fetcher).toHaveBeenCalledTimes(2);
});

test("a body that is not wasm is a load failure", async () => {
  vi.stubGlobal("fetch", async () => new Response("<!doctype html>", { status: 200 }));
  await expect(loadEngine("/not-wasm")).rejects.toThrow("Can't load the rules engine.");
});
