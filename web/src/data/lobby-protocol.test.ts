import { expect, test } from "vitest";
import { keys } from "./keys";
import { lobbyMessageOf, staleKeys } from "./lobby-protocol";

test("table messages make the tables stale; the online count does not", () => {
  const base = { channel: "lobby", seq: 1 };
  const removed = { ...base, type: "table_removed", payload: { table_id: 4 } } as const;
  expect(staleKeys(removed)).toEqual([keys.tables]);
  expect(staleKeys({ ...base, type: "online", payload: { count: 3 } })).toEqual([]);
});

test("a started table and a reconnect make the active game stale", () => {
  const base = { channel: "lobby", seq: 1 };
  const started = { ...base, type: "table_started", payload: { table_id: 4, game_id: 9 } } as never;
  expect(staleKeys(started)).toContainEqual(keys.active_game);
  expect(staleKeys(started)).toContainEqual(keys.games);
  const snapshot = { ...base, type: "snapshot", payload: { online_count: 1, started: null } };
  expect(staleKeys(snapshot as never)).toContainEqual(keys.active_game);
});

test("only lobby envelopes of a known type are accepted", () => {
  const good = { channel: "lobby", seq: 1, type: "online", payload: { count: 2 } };
  expect(lobbyMessageOf(good)?.type).toBe("online");
  expect(lobbyMessageOf({ ...good, channel: "game:1" })).toBeNull();
  expect(lobbyMessageOf({ ...good, type: "dance" })).toBeNull();
});

test("fields the lobby reads must have the right types", () => {
  const base = { channel: "lobby", seq: 1 };
  const bad = (type: string, payload: object) => lobbyMessageOf({ ...base, type, payload });
  expect(bad("online", { count: "2" })).toBeNull();
  expect(bad("snapshot", { tables: [], online_count: 1, started: { game_id: 1 } })).toBeNull();
  expect(bad("snapshot", { tables: [], online_count: 1 })).toBeNull();
  expect(bad("snapshot", { tables: [], online_count: 1, started: null })).not.toBeNull();
  expect(bad("table_started", { table_id: 1 })).toBeNull();
});
