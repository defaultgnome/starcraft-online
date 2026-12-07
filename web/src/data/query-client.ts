import { MutationCache, QueryCache, QueryClient } from "@tanstack/solid-query";
import { ApiError } from "./errors";
import { keys } from "./keys";

const query_retries_max = 2;

/** `notify` shows a failed mutation; a mutation with `meta.silent` shows its own. */
export function createQueryClient(notify: (message: string) => void): QueryClient {
  // A 401 anywhere means the session may be gone: ask again, and the guard redirects.
  const recheck = (error: Error) => {
    if (error instanceof ApiError && error.status === 401) {
      client.invalidateQueries({ queryKey: keys.me });
    }
  };
  const client: QueryClient = new QueryClient({
    defaultOptions: { queries: { retry: shouldRetry } },
    queryCache: new QueryCache({ onError: recheck }),
    mutationCache: new MutationCache({
      onError: (error, _variables, _result, mutation) => {
        recheck(error);
        if (mutation.meta?.silent !== true) notify(error.message);
      },
    }),
  });
  return client;
}

/** A 4xx answers the same way every time. */
function shouldRetry(failure_count: number, error: Error): boolean {
  const refused = error instanceof ApiError && error.status >= 400 && error.status < 500;
  return !refused && failure_count < query_retries_max;
}
