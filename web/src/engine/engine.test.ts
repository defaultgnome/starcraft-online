import { expect, test } from "vitest";
import type { EngineExports, ListTotalsInput, TableSettings } from "../gen/engine";
import { EngineError, engineFrom } from "./engine";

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
