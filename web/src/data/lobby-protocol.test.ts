import { expect, test } from "vitest";
import { keys } from "./keys";
import { backoffDelay_ms, parseLobbyMessage, staleKeys } from "./lobby-protocol";

test("reconnect delay doubles from 1s and caps at 30s", () => {
  const delays = [0, 1, 2, 3, 4, 5, 6, 100].map(backoffDelay_ms);
  expect(delays).toEqual([1000, 2000, 4000, 8000, 16000, 30000, 30000, 30000]);
});

test("table messages make the tables stale; the online count does not", () => {
  const base = { channel: "lobby", seq: 1 };
  const removed = { ...base, type: "table_removed", payload: { table_id: 4 } } as const;
  expect(staleKeys(removed)).toEqual([keys.tables]);
  expect(staleKeys({ ...base, type: "online", payload: { count: 3 } })).toEqual([]);
});

test("only well-formed lobby envelopes are accepted", () => {
  const good = '{"channel":"lobby","seq":1,"type":"online","payload":{"count":2}}';
  expect(parseLobbyMessage(good)?.type).toBe("online");
  expect(parseLobbyMessage("nope")).toBeNull();
  expect(parseLobbyMessage('{"channel":"game:1","type":"online","payload":{}}')).toBeNull();
  expect(parseLobbyMessage('{"channel":"lobby","type":"dance","payload":{}}')).toBeNull();
  expect(parseLobbyMessage('{"channel":"lobby","type":"online"}')).toBeNull();
});
