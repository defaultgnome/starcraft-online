import engine_url from "../../../zig-out/bin/engine.wasm?url";
import { ApiError } from "../data/errors";
import { type Engine, instantiateEngineResponse } from "./engine";

let loading: Promise<Engine> | null = null;

/**
 * The rules engine, fetched once per page load. `vite build` hashes the file's name and the
 * server caches it for good; a missing file fails the build, which says "run `zig build`".
 * A failure is forgotten, so the next call fetches again.
 */
export function loadEngine(): Promise<Engine> {
  loading ??= fetchEngine().catch((error: unknown) => {
    loading = null;
    throw error;
  });
  return loading;
}

async function fetchEngine(): Promise<Engine> {
  try {
    const response = await fetch(engine_url);
    if (!response.ok) throw new Error(`engine.wasm: ${response.status}`);
    return await instantiateEngineResponse(response);
  } catch (cause) {
    console.error("The rules engine did not load:", cause);
    throw new ApiError(0, "unavailable", "Can't load the rules engine.");
  }
}
