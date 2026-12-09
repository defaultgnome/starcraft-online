import { useMutation, useQueryClient } from "@tanstack/solid-query";
import type * as wire from "../gen/api";
import { api, type Method } from "./client";
import { keys } from "./keys";
import { signOutMark } from "./session";
import { adoptUser } from "./session-cache";

// Account forms show failures next to their fields, so their mutations are silent (no toast).

export const useLogin = () => useSignIn<wire.LoginRequest>("/api/auth/login");
export const useRegister = () => useSignIn<wire.RegisterRequest>("/api/auth/register");
export const useGuest = () => useSignIn<void>("/api/auth/guest");
export const useConfirmReset = () => useSignIn<wire.ResetConfirm>("/api/auth/reset/confirm");

export const useLogout = () => useSignOut(() => api<void>("POST", "/api/auth/logout"));
export const useDeleteMe = () =>
  useSignOut((body: wire.AccountDelete) => api<void>("DELETE", "/api/me", body));

export const useUpdateMe = () =>
  useMeWrite((body: wire.MeUpdate) => api<wire.Me>("PUT", "/api/me", body));
export const useUnlinkDiscord = () => useMeWrite(() => api<wire.Me>("DELETE", "/api/me/discord"));

/** The link signs nobody in, so the answered `Me` is not the session: ask again who this is. */
export function useVerifyEmail() {
  const client = useQueryClient();
  return useMutation(() => ({
    mutationFn: (body: wire.EmailToken) => api<wire.Me>("POST", "/api/auth/verify-email", body),
    meta: { silent: true },
    onSuccess: () => client.invalidateQueries({ queryKey: keys.me }),
  }));
}

export function useChangePassword() {
  const client = useQueryClient();
  return useMutation(() => ({
    mutationFn: (body: wire.PasswordChange) => api<void>("POST", "/api/me/password", body),
    meta: { silent: true },
    // A first password changes `has_password`.
    onSuccess: () => client.invalidateQueries({ queryKey: keys.me }),
  }));
}

export function useRequestReset() {
  return useMutation(() => ({
    mutationFn: (body: wire.ResetRequest) => api<void>("POST", "/api/auth/reset/request", body),
    meta: { silent: true },
  }));
}

export const useCreateList = () =>
  useWrite(keys.lists, (body: wire.ListInput) => api<wire.ArmyList>("POST", "/api/lists", body));
export const useUpdateList = () =>
  useWrite(keys.lists, (list: { id: number; input: wire.ListInput }) =>
    api<wire.ArmyList>("PUT", `/api/lists/${list.id}`, list.input),
  );
export const useDeleteList = () =>
  useWrite(keys.lists, (id: number) => api<void>("DELETE", `/api/lists/${id}`));

export const useCreateTable = () =>
  useWrite(keys.tables, (body: wire.TableCreate) => api<wire.Table>("POST", "/api/tables", body));
export const useUpdateTable = () => useTableWrite<wire.TableCreate, wire.Table>("PUT", "");
export const useJoinTable = () => useTableWrite<wire.TableJoin, wire.Table>("POST", "/join");
export const useSetSeat = () => useTableWrite<wire.SeatUpdate, wire.Table>("PUT", "/seat");
export const useLeaveTable = () => useTableWrite<undefined, void>("POST", "/leave");
export const useStartTable = () => useTableWrite<undefined, wire.TableStarted>("POST", "/start");

/** Opens a table that goes on from a saved game. */
export const useResumeGame = () =>
  useWrite(keys.tables, (game_id: number) =>
    api<wire.Table>("POST", `/api/games/${game_id}/resume`),
  );

function useTableWrite<Body, Result>(method: Method, suffix: string) {
  return useWrite(keys.tables, (table: { id: number; body: Body }) =>
    api<Result>(method, `/api/tables/${table.id}${suffix}`, table.body),
  );
}

/** A write that makes everything under `key` stale. */
function useWrite<Variables, Result>(
  key: readonly unknown[],
  write: (variables: Variables) => Promise<Result>,
) {
  const client = useQueryClient();
  return useMutation(() => ({
    mutationFn: write,
    onSuccess: () => client.invalidateQueries({ queryKey: key }),
  }));
}

/** A write that answers with the new `Me`. */
function useMeWrite<Variables>(write: (variables: Variables) => Promise<wire.Me>) {
  const client = useQueryClient();
  return useMutation(() => ({
    mutationFn: write,
    onSuccess: (me: wire.Me) => {
      client.setQueryData(keys.me, me);
    },
  }));
}

function useSignIn<Body>(path: string) {
  const client = useQueryClient();
  return useMutation(() => ({
    mutationFn: (body: Body) => api<wire.Me>("POST", path, body),
    meta: { silent: true },
    onSuccess: (me: wire.Me) => adoptUser(client, me),
  }));
}

/** Signing out forgets everything read as that user. */
function useSignOut<Variables = void>(write: (variables: Variables) => Promise<void>) {
  const client = useQueryClient();
  return useMutation(() => ({
    mutationFn: write,
    onSuccess: () => {
      signOutMark.set(true);
      adoptUser(client, null);
    },
  }));
}

/** For `.then(ok, reported)`: the query client already toasts a failed write. */
export const reported = () => {};
