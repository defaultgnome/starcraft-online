import { useQuery, useQueryClient } from "@tanstack/solid-query";
import type { Health } from "../gen/api";
import type { ContentData } from "../gen/data";
import { api } from "./client";
import { ApiError } from "./errors";
import { keys } from "./keys";

/** The Content Data of the Rules Version the server runs. */
export function useContentData() {
  const client = useQueryClient();
  return useQuery(() => ({
    queryKey: keys.content,
    staleTime: Number.POSITIVE_INFINITY,
    queryFn: async (): Promise<ContentData> => {
      const health = await client.fetchQuery({
        queryKey: keys.health,
        queryFn: () => api<Health>("GET", "/api/health"),
      });
      return fetchContent(health.rules_version);
    },
  }));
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
