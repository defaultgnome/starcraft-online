import { describe, expect, it } from "vitest";
import type { Limits, Table } from "../../gen/api";
import {
  default_settings,
  fitName,
  inviteLink,
  inviteQuery,
  listLine,
  listsFor,
  tableClosed,
  settingsLock,
  limitsFor,
  matchTables,
  nameFits,
  parseInvite,
  parseWhole,
  resourcesLabel,
  sizeChoice,
  startHint,
  tableOf,
  timerChoice,
} from "./table-view";
import { table_name_bytes_max } from "../../gen/limits";

function table(id: number, name: string, guest_id: number | null = null): Table {
  const seat = (user_id: number) => ({
    user: { id: user_id, username: "u", icon_id: 0, deleted: false, guest: false },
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
    resumed: null,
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
    const limits: Limits[] = [
      { scale: "skirmish" },
      { scale: "standard" },
      { custom: { minerals_max: 1500, gas_max: 7 } },
    ];
    expect(limits.map(resourcesLabel)).toEqual(["1K", "2K", "1.5K"]);
  });

  it("starts a table at Skirmish, which is not Custom", () => {
    expect(default_settings.limits).toEqual({ scale: "skirmish" });
  });

  it("picks a size, and Custom starts from the current limits", () => {
    expect(sizeChoice({ scale: "skirmish" })).toBe("1k");
    expect(sizeChoice({ scale: "standard" })).toBe("2k");
    expect(sizeChoice({ custom: { minerals_max: 1000, gas_max: 100 } })).toBe("custom");
    expect(limitsFor("2k", { scale: "skirmish" }, null)).toEqual({ scale: "standard" });
    const start = { minerals_max: 2000, gas_max: 200 };
    expect(limitsFor("custom", { scale: "standard" }, start)).toEqual({ custom: start });
    expect(limitsFor("custom", { scale: "standard" }, null)).toEqual({ scale: "standard" });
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

  it("counts a table name in UTF-8 bytes, as the server does", () => {
    expect(nameFits("a".repeat(table_name_bytes_max))).toBe(true);
    expect(nameFits("a".repeat(table_name_bytes_max + 1))).toBe(false);
    // 20 two-byte letters fit exactly; 21 are 42 bytes though only 21 characters.
    expect(nameFits("é".repeat(table_name_bytes_max / 2))).toBe(true);
    expect(nameFits("é".repeat(table_name_bytes_max / 2 + 1))).toBe(false);
  });

  it("cuts an overlong name to the longest prefix that fits, whole characters only", () => {
    expect(fitName("short")).toBe("short");
    expect(fitName("a".repeat(table_name_bytes_max + 5))).toBe("a".repeat(table_name_bytes_max));
    expect(fitName(`${"a".repeat(table_name_bytes_max - 1)}é`)).toBe(
      "a".repeat(table_name_bytes_max - 1),
    );
    expect(fitName("😀".repeat(20))).toBe("😀".repeat(table_name_bytes_max / 4));
  });
});

describe("the open table page", () => {
  const list = (limits: Limits) => ({ name: "Iron", faction: "terran", minerals: 995, limits });
  const skirmish = list({ scale: "skirmish" });
  const standard = list({ scale: "standard" });
  const custom = list({ custom: { minerals_max: 1500, gas_max: 150 } });

  it("previews a list as name, minerals and faction", () => {
    expect(listLine({ name: "Iron", minerals: 1000, faction: "zerg" })).toBe(
      "Iron · 1,000 minerals · Zerg",
    );
  });

  it("offers a scale table its scale's lists, and a Custom table all of them", () => {
    const all = [skirmish, standard, custom];
    expect(listsFor(all, { scale: "skirmish" })).toEqual([skirmish]);
    expect(listsFor(all, { scale: "standard" })).toEqual([standard]);
    expect(listsFor(all, custom.limits)).toEqual(all);
  });

  it("leaves only when a table it showed is gone and did not start", () => {
    expect(tableClosed(3, null, null)).toBe(true);
    expect(tableClosed(3, null, 2)).toBe(true);
    expect(tableClosed(3, null, 3)).toBe(false);
    expect(tableClosed(null, null, null)).toBe(false);
    expect(tableClosed(undefined, null, null)).toBe(false);
    expect(tableClosed(3, 3, null)).toBe(false);
    expect(tableClosed(3, undefined, null)).toBe(false);
  });

  it("shares a private table as a link carrying its code", () => {
    expect(inviteLink("https://sc.test", "/play", 3, "AB-CD")).toBe(
      "https://sc.test/play?table=3&code=AB-CD",
    );
  });
});

describe("settingsLock", () => {
  const table = (...ready: boolean[]) => ({ seats: ready.map((is) => ({ ready: is })) });
  const note = "Match settings are locked while a player is ready";

  it("lets only the host edit while nobody is ready", () => {
    expect(settingsLock(null, true)).toEqual({ locked: false, note: null });
    expect(settingsLock(table(false, false), true)).toEqual({ locked: false, note: null });
    expect(settingsLock(table(false, false), false)).toEqual({ locked: true, note: null });
  });

  it("locks both once either is ready, and says why", () => {
    for (const hosting of [true, false]) {
      expect(settingsLock(table(false, true), hosting)).toEqual({ locked: true, note });
      expect(settingsLock(table(true, false), hosting)).toEqual({ locked: true, note });
    }
  });
});
