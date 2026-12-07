/** What the mock server holds at start: the people and numbers of the mockups. */
import type * as wire from "../gen/api";
import { settings_default } from "./settings-schema";

const day_s = 86_400;
const now_s = Math.floor(Date.now() / 1000);

// ponytail: the mock prices only the Units its seed uses.
export const unit_minerals: Partial<Record<wire.UnitProfileId, number>> = {
  marine: 50,
  marauder: 100,
};

export function minerals(units: wire.ListUnit[]): number {
  return units.reduce((sum, unit) => sum + (unit_minerals[unit.profile] ?? 0), 0);
}

export function user(id: number, username: string): wire.PublicUser {
  return { id, username, icon_id: 0, deleted: false };
}

export const mira = user(1, "Commander Mira");
const vex = user(2, "Vex Halloran");
const ari = user(3, "Ari Tamsin");
export const users = [mira, vex, ari];

export function seedMe(): wire.Me {
  return {
    id: mira.id,
    username: mira.username,
    email: "mira@example.test",
    email_verified: true,
    has_password: true,
    discord_linked: false,
    icon_id: 0,
    settings: settings_default,
    created_at_s: Date.UTC(2026, 4, 12) / 1000,
  };
}

function list(id: number, name: string, scale: wire.EngagementScale, models: number[]) {
  const units = models.map((count, index): wire.ListUnit => {
    return { profile: index % 2 === 0 ? "marine" : "marauder", models: count };
  });
  const updated_at_s = now_s - id * day_s;
  return { id, name, faction: "terran", scale, units, minerals: minerals(units), updated_at_s };
}

export function seedLists(): wire.ArmyList[] {
  return [
    list(1, "Raynor's Raiders", "standard", [9, 3, 6, 2]) as wire.ArmyList,
    list(2, "Bunker Line", "standard", [6, 3, 6]) as wire.ArmyList,
    list(3, "Quick Strike", "skirmish", [6, 2]) as wire.ArmyList,
  ];
}

export function tableSettings(scale: wire.EngagementScale): wire.TableSettings {
  const minerals_limit = scale === "standard" ? 2000 : 1000;
  const map = "ashfall_ruins";
  return { scale, minerals_limit, clock_minutes: 45, ranked: true, map, private: false };
}

export function seedTables(): wire.Table[] {
  const open = (id: number, host: wire.PublicUser, scale: wire.EngagementScale): wire.Table => ({
    id,
    name: `${host.username}'s table`,
    host_id: host.id,
    seats: [{ user: host, list: null, ready: false }, null],
    settings: tableSettings(scale),
    status: "waiting",
    invite_code: null,
    created_at_s: now_s - id * 60,
  });
  return [open(1, vex, "standard"), open(2, ari, "skirmish")];
}

export function seedHistory(): wire.HistoryEntry[] {
  const results: wire.GameResult[] = ["win", "win", "loss", "win", "draw", "loss"];
  return results.map((result, index) => {
    const created_at_s = now_s - (index + 1) * 3 * day_s;
    const other = result === "win" ? "loss" : result === "loss" ? "win" : "draw";
    const vp = { win: 12, draw: 8, loss: 5 };
    return {
      game_id: results.length - index,
      status: "finished",
      ranked: true,
      scale: index % 3 === 2 ? "skirmish" : "standard",
      created_at_s,
      ended_at_s: created_at_s + 3600,
      me: { user: mira, faction: "terran", vp: vp[result], result },
      opponent: {
        user: index % 2 === 0 ? vex : ari,
        faction: index % 2 === 0 ? "zerg" : "protoss",
        vp: vp[other],
        result: other,
      },
    };
  });
}

export function profileOf(who: wire.PublicUser): wire.Profile {
  const record = { games: 143, wins: 100, losses: 43 };
  return {
    user: who,
    joined_at_s: seedMe().created_at_s,
    last_seen_at_s: now_s - 7 * day_s,
    record,
    by_faction: [{ faction: "terran", record }],
    win_streak: 10,
    win_streak_best: 13,
  };
}

export function seedLeaderboard(): wire.LeaderboardEntry[] {
  return users.map((who, index) => {
    const record = { games: 143 - index * 30, wins: 100 - index * 30, losses: 43 };
    return { rank: index + 1, user: who, record };
  });
}
