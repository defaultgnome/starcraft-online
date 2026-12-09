import { expect, test, vi } from "vitest";
import { keys } from "./keys";
import { lobbyChannel } from "./lobby-channel";

function setup() {
  const calls: string[] = [];
  const handler = lobbyChannel({
    invalidate: (key) => calls.push(`invalidate ${JSON.stringify(key)}`),
    setOnline: (count) => calls.push(`online ${count}`),
    started: (started) => calls.push(`started ${started.game_id}`),
    dead: () => calls.push("dead"),
  });
  return { handler, calls };
}

const snapshot = (started: object | null) => ({
  channel: "lobby",
  seq: 1,
  type: "snapshot",
  payload: { tables: [], online_count: 4, started },
});

test("the snapshot sets the online count and reports a start", () => {
  const { handler, calls } = setup();
  handler.receive(snapshot({ table_id: 2, game_id: 9 }));
  expect(calls).toEqual([
    "online 4",
    "started 9",
    `invalidate ${JSON.stringify(keys.tables)}`,
    `invalidate ${JSON.stringify(keys.active_game)}`,
    `invalidate ${JSON.stringify(keys.games)}`,
  ]);
});

test("a refused lobby is reported as dead; a refused command is not", () => {
  const { handler, calls } = setup();
  handler.refused("no_commands", true);
  expect(calls).toEqual([]);
  handler.refused("too_many_subscriptions", true);
  expect(calls).toEqual(["dead"]);
});

test("a snapshot without a start reports none", () => {
  const { handler, calls } = setup();
  handler.receive(snapshot(null));
  expect(calls.some((call) => call.startsWith("started"))).toBe(false);
});

test("table_started is reported before the tables are invalidated", () => {
  const { handler, calls } = setup();
  handler.receive({
    channel: "lobby",
    seq: 2,
    type: "table_started",
    payload: { table_id: 2, game_id: 9 },
  });
  expect(calls).toEqual([
    "started 9",
    `invalidate ${JSON.stringify(keys.tables)}`,
    `invalidate ${JSON.stringify(keys.active_game)}`,
    `invalidate ${JSON.stringify(keys.games)}`,
  ]);
});

test("online sets the count only; unknown types are ignored", () => {
  const { handler, calls } = setup();
  handler.receive({ channel: "lobby", seq: 3, type: "online", payload: { count: 7 } });
  handler.receive({ channel: "lobby", seq: 4, type: "dance", payload: {} });
  expect(calls).toEqual(["online 7"]);
});

test("snapshots reset the sequence", () => {
  expect(setup().handler.resets.has("snapshot")).toBe(true);
});

test("a refusal only warns", () => {
  const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
  setup().handler.refused("no_commands", true);
  expect(warn).toHaveBeenCalledOnce();
  warn.mockRestore();
});
