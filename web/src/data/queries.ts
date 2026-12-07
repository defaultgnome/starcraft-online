import { useQuery } from "@tanstack/solid-query";
import type * as wire from "../gen/api";
import { api } from "./client";
import { ApiError } from "./errors";
import { keys } from "./keys";

/** `null` means signed out: a 401 here is an answer, not a failure. */
export function useMe() {
  return useQuery(() => ({
    queryKey: keys.me,
    queryFn: async (): Promise<wire.Me | null> => {
      try {
        return await api<wire.Me>("GET", "/api/me");
      } catch (error) {
        if (error instanceof ApiError && error.status === 401) return null;
        throw error;
      }
    },
  }));
}

export function useLists() {
  return useQuery(() => ({
    queryKey: keys.lists,
    queryFn: () => api<wire.ArmyList[]>("GET", "/api/lists"),
  }));
}

/** The API has no single-list read: this picks from the lists. `null` if it is not there. */
export function useList(id: () => number) {
  return useQuery(() => {
    const list_id = id();
    return {
      queryKey: keys.lists,
      queryFn: () => api<wire.ArmyList[]>("GET", "/api/lists"),
      select: (lists: wire.ArmyList[]) => lists.find((list) => list.id === list_id) ?? null,
    };
  });
}

export function useTables() {
  return useQuery(() => ({
    queryKey: keys.tables,
    queryFn: () => api<wire.Table[]>("GET", "/api/tables"),
  }));
}

export function useTable(id: () => number) {
  return useQuery(() => {
    const table_id = id();
    return {
      queryKey: keys.table(table_id),
      queryFn: () => api<wire.Table>("GET", `/api/tables/${table_id}`),
    };
  });
}

export function useProfile(user_id: () => number) {
  return useQuery(() => {
    const id = user_id();
    return {
      queryKey: keys.profile(id),
      queryFn: () => api<wire.Profile>("GET", `/api/users/${id}`),
    };
  });
}

/** ponytail: first page only; `useInfiniteQuery` on `next_before` when someone needs more. */
export function useHistory(user_id: () => number) {
  return useQuery(() => {
    const id = user_id();
    return {
      queryKey: keys.history(id),
      queryFn: () => api<wire.HistoryPage>("GET", `/api/users/${id}/history`),
    };
  });
}

export function useLeaderboard() {
  return useQuery(() => ({
    queryKey: keys.leaderboard,
    queryFn: () => api<wire.LeaderboardEntry[]>("GET", "/api/leaderboard"),
  }));
}
