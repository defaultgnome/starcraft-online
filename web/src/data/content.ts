import { useQuery } from "@tanstack/solid-query";
import type { Health } from "../gen/api";
import type { ContentData } from "../gen/data";
import { api } from "./client";
import { ApiError } from "./errors";
import { keys } from "./keys";

const health_stale_ms = 60_000;

/**
 * The Content Data of the Rules Version the server runs. Keyed by that version, so a server that
 * moves to a new version is not answered from the old one's data.
 */
export function useContentData() {
  const health = useQuery(() => ({
    queryKey: keys.health,
    staleTime: health_stale_ms,
    queryFn: () => api<Health>("GET", "/api/health"),
  }));
  const version = () => health.data?.rules_version;
  const content = useQuery(() => {
    const rules_version = version();
    return {
      queryKey: keys.content(rules_version ?? ""),
      enabled: rules_version !== undefined,
      staleTime: Number.POSITIVE_INFINITY,
      queryFn: (): Promise<ContentData> => fetchContent(rules_version ?? ""),
    };
  });
  // Shaped like one query, for `Async`.
  return {
    get data() {
      return version() === undefined ? undefined : content.data;
    },
    get error() {
      return content.error ?? health.error;
    },
    get isPending() {
      return health.isPending || (content.isPending && !content.isLoadingError);
    },
    get isLoadingError() {
      return health.isLoadingError || content.isLoadingError;
    },
    get isSuccess() {
      return content.isSuccess;
    },
    refetch: () => (health.isLoadingError ? health.refetch() : content.refetch()),
  };
}

export async function fetchContent(rules_version: string): Promise<ContentData> {
  const failed = "Can't load the unit data.";
  let response: Response;
  try {
    response = await fetch(`/data/data-${rules_version}.json`);
  } catch {
    throw new ApiError(0, "unavailable", failed);
  }
  if (!response.ok) throw new ApiError(response.status, "not_found", failed);
  return (await response.json()) as ContentData;
}
