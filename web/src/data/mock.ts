/**
 * Dev-only fake server (VITE_API=mock): the API in memory, forgotten on reload. Any password
 * signs in. `?signedout` in the page URL starts signed out.
 */
import type * as wire from "../gen/api";
import * as seed from "./mock-seed";

const latency_ms_min = 100;
const latency_ms_spread = 200;

const state = {
  signed_in: !(globalThis.location?.search ?? "").includes("signedout"),
  me: seed.seedMe(),
  lists: seed.seedLists(),
  tables: seed.seedTables(),
  next_id: 100,
};

interface Request {
  /** The number in the path, 0 when it has none. */
  id: number;
  body: unknown;
}

/** Returns the response body; `undefined` is a 204. */
type Handler = (request: Request) => unknown;

class Refusal {
  constructor(
    readonly status: number,
    readonly code: wire.FailureCode,
    readonly message: string,
  ) {}
}

export async function mockFetch(path: string, init?: RequestInit): Promise<Response> {
  if (import.meta.env.MODE !== "test") {
    const delay_ms = latency_ms_min + Math.random() * latency_ms_spread;
    await new Promise((resolve) => setTimeout(resolve, delay_ms));
  }
  const url = path.split("?")[0] ?? path;
  const id = Number(/\/(\d+)(\/|$)/.exec(url)?.[1] ?? 0);
  const route = `${init?.method ?? "GET"} ${url.replace(/\/\d+(?=\/|$)/, "/:id")}`;
  const body: unknown = typeof init?.body === "string" ? JSON.parse(init.body) : undefined;
  try {
    const handler = routes[route];
    if (!handler) throw new Refusal(404, "not_found", "Not found.");
    if (needsUser(route) && !state.signed_in) {
      throw new Refusal(401, "unauthorized", "Sign in first.");
    }
    const result = handler({ id, body });
    if (result === undefined) return new Response(null, { status: 204 });
    return Response.json(result);
  } catch (error) {
    if (!(error instanceof Refusal)) throw error;
    const failure: wire.Failure = { code: error.code, message: error.message, field: null };
    return Response.json(failure, { status: error.status });
  }
}

function needsUser(route: string): boolean {
  return / \/api\/(me|lists|tables)/.test(route);
}

function signIn(): wire.Me {
  state.signed_in = true;
  return state.me;
}

function signOut(): void {
  state.signed_in = false;
}

function found<T extends { id: number }>(items: T[], id: number): T {
  const item = items.find((candidate) => candidate.id === id);
  if (!item) throw new Refusal(404, "not_found", "Not found.");
  return item;
}

function saveList(id: number, input: wire.ListInput): wire.ArmyList {
  const updated_at_s = Math.floor(Date.now() / 1000);
  const list = { ...input, id, minerals: seed.minerals(input.units), updated_at_s };
  state.lists = [list, ...state.lists.filter((other) => other.id !== id)];
  return list;
}

function mySeat(): wire.Seat {
  const { id, username } = state.me;
  return { user: seed.user(id, username), list: null, ready: false };
}

function createTable({ name, settings }: wire.TableCreate): wire.Table {
  const table: wire.Table = {
    id: state.next_id++,
    name,
    host_id: state.me.id,
    seats: [mySeat(), null],
    settings,
    status: "waiting",
    invite_code: settings.private ? "MOCK-CODE" : null,
    created_at_s: Math.floor(Date.now() / 1000),
  };
  state.tables.push(table);
  return table;
}

function setSeat(table: wire.Table, update: wire.SeatUpdate): wire.Table {
  const seat = table.seats.find((candidate) => candidate?.user.id === state.me.id);
  if (!seat) throw new Refusal(403, "forbidden", "You are not at this table.");
  const list = state.lists.find((candidate) => candidate.id === update.list_id);
  seat.list = list ?? null;
  seat.ready = update.ready;
  table.status = table.seats.every((other) => other?.ready) ? "ready" : "waiting";
  return table;
}

function leaveTable(table: wire.Table): void {
  if (table.host_id === state.me.id) {
    state.tables = state.tables.filter((other) => other !== table);
    return;
  }
  table.seats = table.seats.map((seat) => (seat?.user.id === state.me.id ? null : seat));
  table.status = "waiting";
}

const account_routes: Record<string, Handler> = {
  "GET /api/health": (): wire.Health => ({ ok: true, rules_version: "2026.12.0" }),
  "POST /api/auth/register": ({ body }) => {
    const { username, email } = body as wire.RegisterRequest;
    state.me = { ...state.me, username, email, email_verified: false };
    return signIn();
  },
  "POST /api/auth/login": () => signIn(),
  "POST /api/auth/logout": signOut,
  "GET /api/me": () => state.me,
  "PUT /api/me": ({ body }) => {
    state.me = { ...state.me, ...(body as wire.MeUpdate) };
    return state.me;
  },
  "DELETE /api/me": signOut,
  "POST /api/me/password": () => undefined,
  "DELETE /api/me/discord": () => {
    state.me = { ...state.me, discord_linked: false };
    return state.me;
  },
  "POST /api/auth/verify-email": () => {
    state.me = { ...state.me, email_verified: true };
    return state.me;
  },
  "POST /api/auth/reset/request": () => undefined,
  "POST /api/auth/reset/confirm": () => signIn(),
};

const game_routes: Record<string, Handler> = {
  "GET /api/lists": () => state.lists,
  "POST /api/lists": ({ body }) => saveList(state.next_id++, body as wire.ListInput),
  "PUT /api/lists/:id": ({ id, body }) =>
    saveList(found(state.lists, id).id, body as wire.ListInput),
  "DELETE /api/lists/:id": ({ id }) => {
    const list = found(state.lists, id);
    state.lists = state.lists.filter((other) => other !== list);
  },
  "POST /api/lists/:id/validate": ({ id }): wire.ListValidation => {
    found(state.lists, id);
    return { legal: true, problems: [] };
  },
  "GET /api/users/:id": ({ id }) => seed.profileOf(found(seed.users, id)),
  "GET /api/users/:id/history": ({ id }): wire.HistoryPage => {
    const entries = found(seed.users, id) === seed.mira ? seed.seedHistory() : [];
    return { entries, next_before: null };
  },
  "GET /api/leaderboard": () => seed.seedLeaderboard(),
  "GET /api/tables": () => state.tables,
  "POST /api/tables": ({ body }) => createTable(body as wire.TableCreate),
  "GET /api/tables/:id": ({ id }) => found(state.tables, id),
  "PUT /api/tables/:id": ({ id, body }) => {
    const table = found(state.tables, id);
    Object.assign(table, body as wire.TableCreate, { status: "waiting" });
    for (const seat of table.seats) if (seat) seat.ready = false;
    return table;
  },
  "POST /api/tables/:id/join": ({ id }) => {
    const table = found(state.tables, id);
    if (table.seats[1]) throw new Refusal(409, "conflict", "That table is full.");
    table.seats = [table.seats[0] ?? null, mySeat()];
    return table;
  },
  "POST /api/tables/:id/leave": ({ id }) => leaveTable(found(state.tables, id)),
  "PUT /api/tables/:id/seat": ({ id, body }) =>
    setSeat(found(state.tables, id), body as wire.SeatUpdate),
  "POST /api/tables/:id/start": ({ id }): wire.TableStarted => {
    const table = found(state.tables, id);
    if (table.status !== "ready") throw new Refusal(409, "conflict", "Both players must be ready.");
    state.tables = state.tables.filter((other) => other !== table);
    return { table_id: id, game_id: state.next_id++ };
  },
};

const routes: Record<string, Handler> = { ...account_routes, ...game_routes };
