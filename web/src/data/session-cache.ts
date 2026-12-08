import type { QueryClient } from "@tanstack/solid-query";
import type { Me } from "../gen/api";
import { keys } from "./keys";

// Content Data and health are the same for everyone, so they outlive a change of user.
const shared = new Set<unknown>([keys.me[0], keys.health[0], keys.content("")[0], keys.engine[0]]);

/**
 * Records who is signed in. When that is a different user (or signed in from signed out, or out),
 * everything read as the previous one is forgotten. A `before` of undefined (a list may have
 * resolved while `me` was pending) counts as a change.
 */
export function adoptUser(client: QueryClient, me: Me | null): void {
  const before = client.getQueryData<Me | null>(keys.me) ?? null;
  const known = client.getQueryData<Me | null>(keys.me) !== undefined;
  client.setQueryData(keys.me, me);
  if (!known || (before?.id ?? null) !== (me?.id ?? null)) forget(client);
}

/**
 * For a `Me` read by the session query itself, which stores its own answer. The very first answer
 * (`before` undefined) forgets nothing: queries started alongside it are about this user already.
 */
export function forgetIfUserChanged(
  client: QueryClient,
  before: Me | null | undefined,
  after: Me | null,
): void {
  if (before === undefined || (before?.id ?? null) === (after?.id ?? null)) return;
  forget(client);
}

// Reset, not remove: mounted observers are told, and refetch as the new user.
function forget(client: QueryClient): void {
  client.resetQueries({ predicate: (query) => !shared.has(query.queryKey[0]) });
}
