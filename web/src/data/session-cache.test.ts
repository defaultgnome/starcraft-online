import { QueryClient, QueryObserver } from "@tanstack/solid-query";
import { expect, test } from "vitest";
import type { Me } from "../gen/api";
import { keys } from "./keys";
import { adoptUser, forgetIfUserChanged } from "./session-cache";

const me = (id: number) => ({ id, username: `u${id}` }) as Me;

function filled(user: Me | null) {
  const client = new QueryClient();
  client.setQueryData(keys.me, user);
  client.setQueryData(keys.lists, ["mine"]);
  client.setQueryData(keys.content("2026.12.0"), { cards: [] });
  return client;
}

test("a different user forgets what was read as the last one, but not content", () => {
  const client = filled(me(1));
  adoptUser(client, me(2));
  expect(client.getQueryData(keys.me)).toEqual(me(2));
  expect(client.getQueryData(keys.lists)).toBeUndefined();
  expect(client.getQueryData(keys.content("2026.12.0"))).toBeDefined();
});

test("signing in from signed out forgets what was read while signed out", () => {
  const client = filled(null);
  adoptUser(client, me(2));
  expect(client.getQueryData(keys.lists)).toBeUndefined();
});

test("the same user keeps everything", () => {
  const client = filled(me(1));
  adoptUser(client, me(1));
  expect(client.getQueryData(keys.lists)).toEqual(["mine"]);
});

test("signing in while the session was still unread forgets what resolved meanwhile", () => {
  const client = new QueryClient();
  client.setQueryData(keys.lists, ["mine"]);
  adoptUser(client, me(1));
  expect(client.getQueryData(keys.lists)).toBeUndefined();
});

test("the session query's very first answer forgets nothing", () => {
  const client = new QueryClient();
  client.setQueryData(keys.lists, ["mine"]);
  forgetIfUserChanged(client, undefined, me(1));
  expect(client.getQueryData(keys.lists)).toEqual(["mine"]);
});

test("a mounted observer is told, and refetches as the new user", async () => {
  const client = filled(me(1));
  let calls = 0;
  const observer = new QueryObserver(client, {
    queryKey: keys.lists,
    queryFn: async () => ["theirs", ++calls],
    staleTime: Number.POSITIVE_INFINITY,
  });
  const seen: unknown[] = [];
  const stop = observer.subscribe((result) => seen.push(result.data));
  forgetIfUserChanged(client, me(1), me(2));
  await new Promise((resolve) => setTimeout(resolve, 10));
  stop();
  expect(seen).toContain(undefined);
  expect(observer.getCurrentResult().data).toEqual(["theirs", calls]);
});

test("signing out forgets everything read as the user", () => {
  const client = filled(me(1));
  adoptUser(client, null);
  expect(client.getQueryData(keys.me)).toBeNull();
  expect(client.getQueryData(keys.lists)).toBeUndefined();
});
