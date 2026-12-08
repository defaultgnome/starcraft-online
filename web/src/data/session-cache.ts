import type { QueryClient } from "@tanstack/solid-query";
import type { Me } from "../gen/api";
import { keys } from "./keys";

// Content Data and health are the same for everyone, so they outlive a change of user.
const shared = new Set<unknown>([keys.me[0], keys.health[0], keys.content("")[0]]);

/**
 * Records who is signed in. When that is a different user (or signed in from signed out, or out),
 * everything read as the previous one is forgotten.
 */
export function adoptUser(client: QueryClient, me: Me | null): void {
  const before = client.getQueryData<Me | null>(keys.me);
  client.setQueryData(keys.me, me);
  forgetIfUserChanged(client, before, me);
}

/** For a `Me` read by the session query itself, which stores its own answer. */
export function forgetIfUserChanged(
  client: QueryClient,
  before: Me | null | undefined,
  after: Me | null,
): void {
  // Undefined: the session was never read, so nothing was read as anyone.
  if (before === undefined || (before?.id ?? null) === (after?.id ?? null)) return;
  client.removeQueries({ predicate: (query) => !shared.has(query.queryKey[0]) });
}
