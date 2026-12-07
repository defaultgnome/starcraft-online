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
      const response = await fetch(`/data/data-${health.rules_version}.json`);
      if (!response.ok) {
        throw new ApiError(response.status, "not_found", "Can't load the unit data.");
      }
      return (await response.json()) as ContentData;
    },
  }));
}
