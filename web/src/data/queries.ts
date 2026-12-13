import { useQuery, useQueryClient } from "@tanstack/solid-query";
import type * as wire from "../gen/api";
import type { Replay } from "../gen/engine";
import { api } from "./client";
import { ApiError } from "./errors";
import { keys } from "./keys";
import { forgetIfUserChanged } from "./session-cache";

/** `null` means signed out: a 401 here is an answer, not a failure. */
export function useMe() {
  const client = useQueryClient();
  return useQuery(() => ({
    queryKey: keys.me,
    queryFn: async (): Promise<wire.Me | null> => {
      const before = client.getQueryData<wire.Me | null>(keys.me);
      let me: wire.Me | null;
      try {
        me = await api<wire.Me>("GET", "/api/me");
      } catch (error) {
        if (!(error instanceof ApiError && error.status === 401)) throw error;
        me = null;
      }
      // Another tab or an expired session may have changed who this is.
      forgetIfUserChanged(client, before, me);
      return me;
    },
  }));
}

export function useLists() {
  return useQuery(() => ({
    queryKey: keys.lists,
    queryFn: () => api<wire.ArmyList[]>("GET", "/api/lists"),
  }));
}

/** `enabled`: there is a session to ask for. */
export function useTables(enabled: () => boolean = () => true) {
  return useQuery(() => ({
    queryKey: keys.tables,
    enabled: enabled(),
    queryFn: () => api<wire.Table[]>("GET", "/api/tables"),
  }));
}

const active_game_poll_ms = 30_000;

/**
 * The caller's newest game to go back to: a live one, or one lost on time that can be played on.
 * `enabled`: there is a session to ask for.
 */
export function useActiveGame(enabled: () => boolean) {
  return useQuery(() => ({
    queryKey: keys.active_game,
    enabled: enabled(),
    // ponytail: polling; a game ending, a play-on or an account deletion reach no push to this
    // tab. Ceiling: up to 30 s stale; replace with a per-user push if that is too slow.
    refetchInterval: active_game_poll_ms,
    queryFn: () => api<wire.ActiveGame>("GET", "/api/me/game"),
  }));
}

/**
 * Who plays a game, and under which Rules Version. Only its status changes, so a game's end
 * invalidates it.
 */
export function useGameInfo(game_id: () => number) {
  return useQuery(() => {
    const id = game_id();
    return {
      queryKey: keys.game(id),
      queryFn: () => api<wire.GameInfo>("GET", `/api/games/${id}`),
    };
  });
}

/**
 * A finished game's first view and every action's events. Not kept once left: a game may be
 * played on after a loss on time, and the screen takes what it opens with. Never retried on its
 * own: each request spends the export allowance.
 */
export function useReplay(game_id: () => number) {
  return useQuery(() => {
    const id = game_id();
    return {
      queryKey: keys.replay(id),
      queryFn: () => api<Replay>("GET", `/api/games/${id}/replay`),
      retry: false,
      gcTime: 0,
      refetchOnWindowFocus: false,
    };
  });
}

/** A `null` id asks nothing: the page has no user to show. */
export function useProfile(user_id: () => number | null) {
  return useQuery(() => {
    const id = user_id();
    return {
      queryKey: keys.profile(id),
      enabled: id !== null,
      queryFn: () => api<wire.Profile>("GET", `/api/users/${id}`),
    };
  });
}

/** Gap: first page only; later pages (`next_before`) are not fetched. */
export function useHistory(user_id: () => number | null) {
  return useQuery(() => {
    const id = user_id();
    return {
      queryKey: keys.history(id),
      enabled: id !== null,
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
