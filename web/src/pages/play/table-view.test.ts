import { describe, expect, it } from "vitest";
import type { Table } from "../../gen/api";
import {
  default_settings,
  inviteQuery,
  matchTables,
  mineralsChange,
  parseInvite,
  parseWhole,
  resourcesLabel,
  startHint,
  tableOf,
  timerChoice,
} from "./table-view";

function table(id: number, name: string, guest_id: number | null = null): Table {
  const seat = (user_id: number) => ({
    user: { id: user_id, username: "u", icon_id: 0, deleted: false },
    list: null,
    ready: false,
  });
  return {
    id,
    name,
    host_id: id * 10,
    seats: [seat(id * 10), guest_id === null ? null : seat(guest_id)],
    settings: default_settings,
    status: "waiting",
    invite_code: null,
    created_at_s: 0,
  };
}

describe("table view", () => {
  it("finds the table a user sits at", () => {
    const tables = [table(1, "a"), table(2, "b", 7)];
    expect(tableOf(tables, 7)?.id).toBe(2);
    expect(tableOf(tables, 10)?.id).toBe(1);
    expect(tableOf(tables, 99)).toBeNull();
    expect(tableOf(tables, null)).toBeNull();
  });

  it("searches table names without case", () => {
    const tables = [table(1, "Orin's Table"), table(2, "Deckard")];
    expect(matchTables(tables, " orin ").map((found) => found.id)).toEqual([1]);
    expect(matchTables(tables, "")).toHaveLength(2);
  });

  it("names timers and resources", () => {
    expect([null, 90, 45, 30].map(timerChoice)).toEqual(["none", "long", "short", "custom"]);
    expect([1000, 2000, 1500].map(resourcesLabel)).toEqual(["1K", "2K", "1.5K"]);
  });

  it("derives the scale from the minerals limit", () => {
    expect(mineralsChange(1000).scale).toBe("skirmish");
    expect(mineralsChange(1500).scale).toBe("standard");
  });

  it("accepts only whole numbers in range", () => {
    expect(parseWhole("60", [10, 240])).toBe(60);
    for (const bad of ["", "9", "241", "6.5", "x"]) expect(parseWhole(bad, [10, 240])).toBeNull();
  });

  it("round-trips an invite link and refuses junk", () => {
    expect(parseInvite(inviteQuery(3, "AB-CD"))).toEqual({ id: 3, code: "AB-CD" });
    expect(parseInvite("?table=x&code=a")).toBeNull();
    expect(parseInvite(inviteQuery(3, null))).toEqual({ id: 3, code: null });
  });

  it("says what still blocks Start", () => {
    expect(startHint(table(1, "a"), true)).toBe("Start unlocks when both seats are filled");
    expect(startHint(table(1, "a", 7), true)).toBe("Start unlocks when both players are ready");
    const ready: Table = { ...table(1, "a", 7), status: "ready" };
    expect(startHint(ready, false)).toBe("Waiting for the host to start");
    expect(startHint(ready, true)).toBe("Both players are ready");
  });
});
