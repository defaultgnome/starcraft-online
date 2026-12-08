import { useQuery } from "@tanstack/solid-query";
import { keys } from "../data/keys";
import type { Engine } from "./engine";
import { loadEngine } from "./load";

// Lazy: only a page that asks downloads the wasm, so the lobby and sign-in do not.
function useEngineQuery() {
  return useQuery(() => ({
    queryKey: keys.engine,
    queryFn: loadEngine,
    staleTime: Number.POSITIVE_INFINITY,
    gcTime: Number.POSITIVE_INFINITY,
  }));
}

/**
 * The rules engine, or `null` until it has loaded (or if it could not). Callers show "—" for
 * engine numbers meanwhile; a list still saves, because the server is the authority.
 */
export function useEngine(): () => Engine | null {
  const query = useEngineQuery();
  return () => query.data ?? null;
}

/** Why the engine could not load, to show inline; `null` while loading or when loaded. */
export function useEngineError(): () => string | null {
  const query = useEngineQuery();
  return () => query.error?.message ?? null;
}
