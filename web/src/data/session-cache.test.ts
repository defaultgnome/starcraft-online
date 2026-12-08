import { QueryClient } from "@tanstack/solid-query";
import { expect, test } from "vitest";
import type { Me } from "../gen/api";
import { keys } from "./keys";
import { adoptUser } from "./session-cache";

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

test("the first answer about who is signed in forgets nothing", () => {
  const client = new QueryClient();
  client.setQueryData(keys.lists, ["mine"]);
  adoptUser(client, me(1));
  expect(client.getQueryData(keys.lists)).toEqual(["mine"]);
});

test("signing out forgets everything read as the user", () => {
  const client = filled(me(1));
  adoptUser(client, null);
  expect(client.getQueryData(keys.me)).toBeNull();
  expect(client.getQueryData(keys.lists)).toBeUndefined();
});
