import { useQuery } from "@tanstack/solid-query";
import type { Health } from "../gen/api";
import type { ContentData } from "../gen/data";
import { api } from "./client";
import { ApiError } from "./errors";
import { keys } from "./keys";

const health_stale_ms = 60_000;

/**
 * The Content Data of the Rules Version the server runs, or of `asked` when given (the
 * `/dev/cards?v=` preview). Keyed by that version, so a server that
 * moves to a new version is not answered from the old one's data.
 */
export function useContentData(asked?: () => string | null | undefined) {
  // With a version asked for, the health query is off, so its pending state is ignored below.
  const health = useQuery(() => ({
    enabled: !asked?.(),
    queryKey: keys.health,
    staleTime: health_stale_ms,
    queryFn: () => api<Health>("GET", "/api/health"),
  }));
  // solid-query reads the options below while the page is set up, where reading `health.data`
  // before it has arrived throws. `dataUpdatedAt` is always readable.
  const version = () =>
    asked?.() || (health.dataUpdatedAt > 0 ? health.data?.rules_version : undefined);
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
      return (health.isPending && !asked?.()) || (content.isPending && !content.isLoadingError);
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

/** Whether `v` can name a Rules Version file: no path tricks. */
export function isVersionName(v: string): boolean {
  return /^[0-9A-Za-z._-]+$/.test(v) && !v.includes("..");
}

export async function fetchContent(rules_version: string): Promise<ContentData> {
  const failed = "Can't load the unit data.";
  let response: Response;
  try {
    response = await fetch(`/data/data-${encodeURIComponent(rules_version)}.json`);
  } catch {
    throw new ApiError(0, "unavailable", failed);
  }
  if (!response.ok) throw new ApiError(response.status, "not_found", failed);
  // An unknown version can be answered with the app's index page: that is "not found".
  if (!response.headers.get("content-type")?.includes("json")) {
    throw new ApiError(404, "not_found", failed);
  }
  let raw: unknown;
  try {
    raw = await response.json();
  } catch {
    throw new ApiError(0, "unavailable", failed);
  }
  const content = contentDataOf(raw, rules_version);
  if (!content) throw new ApiError(0, "unavailable", failed);
  return content;
}

const content_arrays = [
  "units",
  "faction_cards",
  "tactical_cards",
  "creep_cards",
  "virus_cards",
  "deployment_cards",
  "mission_cards",
  "maps",
] as const;

/**
 * `raw` as Content Data, or `null` when it cannot be what was asked for: not an object, the
 * wrong Rules Version (a stale static file), or a table that is not a list. Deeper than that
 * the shape is trusted: both sides are built from the same Zig structs (ADR-0021).
 */
export function contentDataOf(raw: unknown, rules_version: string): ContentData | null {
  if (typeof raw !== "object" || raw === null) return null;
  if (!("rules_version" in raw) || raw.rules_version !== rules_version) return null;
  const tables: Record<string, unknown> = { ...raw };
  const arrays_ok = content_arrays.every((name) => Array.isArray(tables[name]));
  return arrays_ok ? (raw as ContentData) : null;
}
