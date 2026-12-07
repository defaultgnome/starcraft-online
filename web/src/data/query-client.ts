import { MutationCache, QueryClient } from "@tanstack/solid-query";
import { ApiError } from "./errors";

const query_retries_max = 2;

/** `notify` shows a failed mutation; a mutation with `meta.silent` shows its own. */
export function createQueryClient(notify: (message: string) => void): QueryClient {
  return new QueryClient({
    defaultOptions: { queries: { retry: shouldRetry } },
    mutationCache: new MutationCache({
      onError: (error, _variables, _result, mutation) => {
        if (mutation.meta?.silent !== true) notify(error.message);
      },
    }),
  });
}

/** A 4xx answers the same way every time. */
function shouldRetry(failure_count: number, error: Error): boolean {
  const refused = error instanceof ApiError && error.status >= 400 && error.status < 500;
  return !refused && failure_count < query_retries_max;
}
