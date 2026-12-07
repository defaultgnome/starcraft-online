import { expect, test } from "vitest";
import type { ArmyList, HistoryPage, Me, Table } from "../gen/api";
import { mockFetch } from "./mock";

async function call<T>(method: string, path: string, body?: unknown): Promise<T> {
  const response = await mockFetch(path, { method, body: JSON.stringify(body) });
  expect(response.ok, `${method} ${path} ${response.status}`).toBe(true);
  return (response.status === 204 ? undefined : await response.json()) as T;
}

test("the seed matches the plan", async () => {
  const me = await call<Me>("GET", "/api/me");
  expect(me.username).toBe("Commander Mira");
  expect(await call<ArmyList[]>("GET", "/api/lists")).toHaveLength(3);
  expect(await call<Table[]>("GET", "/api/tables")).toHaveLength(2);
  const history = await call<HistoryPage>("GET", `/api/users/${me.id}/history`);
  expect(history.entries).toHaveLength(6);
});

test("sign out, then sign in", async () => {
  await call("POST", "/api/auth/logout");
  expect((await mockFetch("/api/me", { method: "GET" })).status).toBe(401);
  await call("POST", "/api/auth/login", { login: "Commander Mira", password: "x" });
  expect((await call<Me>("GET", "/api/me")).username).toBe("Commander Mira");
});

test("a list can be created, changed and deleted", async () => {
  const input = {
    name: "Rush",
    faction: "terran",
    scale: "skirmish",
    units: [{ profile: "marine", models: 6 }],
  };
  const created = await call<ArmyList>("POST", "/api/lists", input);
  await call("PUT", `/api/lists/${created.id}`, { ...input, name: "Push" });
  const lists = await call<ArmyList[]>("GET", "/api/lists");
  expect(lists.find((list) => list.id === created.id)?.name).toBe("Push");
  await call("DELETE", `/api/lists/${created.id}`);
  expect(await call<ArmyList[]>("GET", "/api/lists")).toHaveLength(3);
});

test("an unknown path is a 404 Failure", async () => {
  const response = await mockFetch("/api/nothing", { method: "GET" });
  expect(response.status).toBe(404);
  expect(await response.json()).toMatchObject({ code: "not_found" });
});
