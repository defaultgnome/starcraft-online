// The rules engine in the browser: engine.wasm behind typed calls. The wasm is a Vite asset
// (see `engine-url.ts`); callers pass its URL to `loadEngine`.

import type {
  Battlefield,
  BattlefieldCheck,
  ClearanceObstacles,
  EngineExports,
  LineOfSight,
  LineOfSightInput,
  WasmResult,
} from "../gen/engine";

export interface Engine {
  checkBattlefield(map: Battlefield): WasmResult<BattlefieldCheck>;
  lineOfSight(input: LineOfSightInput): WasmResult<LineOfSight>;
  clearanceObstacles(map: Battlefield): WasmResult<ClearanceObstacles>;
}

const load_failure = "Can't load the rules engine.";
const memory_failure = "The rules engine ran out of memory.";
/** Bytes before the JSON in a result buffer: its length, little-endian. */
const header_len = 4;

const loading = new Map<string, Promise<Engine>>();

/** Fetches and instantiates engine.wasm once per url; a failed load is retried on the next call. */
export function loadEngine(url: string): Promise<Engine> {
  const cached = loading.get(url);
  if (cached) return cached;
  const started = instantiate(url).catch((error: unknown) => {
    loading.delete(url);
    throw error;
  });
  loading.set(url, started);
  return started;
}

/** The typed calls over raw exports (tests pass fakes). */
export function engineFrom(exports: EngineExports): Engine {
  return {
    checkBattlefield: (map) =>
      call(exports, (p, l) => exports.checkBattlefield(p, l), { map: battlefieldOf(map) }),
    lineOfSight: (input) =>
      call(exports, (p, l) => exports.lineOfSight(p, l), {
        ...input,
        map: battlefieldOf(input.map),
      }),
    clearanceObstacles: (map) =>
      call(exports, (p, l) => exports.clearanceObstacles(p, l), { map: battlefieldOf(map) }),
  };
}

/** Only the fields the engine reads: it refuses unknown ones such as a map file's `art`. */
export function battlefieldOf(map: Battlefield): Battlefield {
  return {
    width: map.width,
    height: map.height,
    terrain: map.terrain.map((piece) => ({
      footprint: piece.footprint,
      size: piece.size,
      kind: piece.kind,
      on: piece.on,
      access_points: piece.access_points,
      group: piece.group,
    })),
  };
}

async function instantiate(url: string): Promise<Engine> {
  try {
    const response = await fetch(url);
    if (!response.ok) throw new Error(load_failure);
    const { instance } = await WebAssembly.instantiate(await response.arrayBuffer(), {});
    return engineFrom(narrow(instance.exports));
  } catch {
    // A fetch error, a missing file, or a body that is not the engine (an HTML fallback page).
    throw new Error(load_failure);
  }
}

/** The export table as `EngineExports`, or an error when engine.wasm is not the engine. */
function narrow(exports: WebAssembly.Exports): EngineExports {
  const { memory, alloc, free, checkBattlefield, lineOfSight, clearanceObstacles } = exports;
  if (
    !(memory instanceof WebAssembly.Memory) ||
    typeof alloc !== "function" ||
    typeof free !== "function" ||
    typeof checkBattlefield !== "function" ||
    typeof lineOfSight !== "function" ||
    typeof clearanceObstacles !== "function"
  ) {
    throw new Error(load_failure);
  }
  // The engine has more exports; the typed calls use only these.
  return exports as unknown as EngineExports;
}

type Export = (ptr: number, len: number) => number;

function call<T>(exports: EngineExports, run: Export, input: object): WasmResult<T> {
  const bytes = new TextEncoder().encode(JSON.stringify(input));
  const ptr = exports.alloc(bytes.length);
  if (ptr === 0) throw new Error(memory_failure);
  let out: number;
  try {
    new Uint8Array(exports.memory.buffer, ptr, bytes.length).set(bytes);
    out = run(ptr, bytes.length);
  } finally {
    exports.free(ptr, bytes.length);
  }
  if (out === 0) throw new Error(memory_failure);
  // The call may have grown memory, which detaches the old buffer: read the fresh one.
  const buffer = exports.memory.buffer;
  const length = new DataView(buffer).getUint32(out, true);
  const json = new TextDecoder().decode(new Uint8Array(buffer, out + header_len, length));
  exports.free(out, header_len + length);
  return JSON.parse(json) as WasmResult<T>;
}
