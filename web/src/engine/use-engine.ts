import { useQuery } from "@tanstack/solid-query";
import { keys } from "../data/keys";
import type { Engine } from "./engine";
import { loadEngine } from "./load";

/**
 * The rules engine, loaded lazily: only a page that asks downloads the wasm, so the lobby and
 * sign-in do not. `engine()` is `null` until it has loaded (or if it could not): callers show
 * "\u2014" for engine numbers meanwhile, and a list still saves, because the server is the
 * authority. `error()` is why it could not load, to show inline.
 */
export function useEngine(): { engine: () => Engine | null; error: () => string | null } {
  const query = useQuery(() => ({
    queryKey: keys.engine,
    queryFn: loadEngine,
    staleTime: Number.POSITIVE_INFINITY,
    gcTime: Number.POSITIVE_INFINITY,
  }));
  return { engine: () => query.data ?? null, error: () => query.error?.message ?? null };
}
