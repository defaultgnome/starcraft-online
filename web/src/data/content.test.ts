import { afterEach, expect, test, vi } from "vitest";
import { contentDataOf, fetchContent, isVersionName } from "./content";

afterEach(() => vi.unstubAllGlobals());

test("a network failure is an ApiError with status 0", async () => {
  vi.stubGlobal("fetch", async () => {
    throw new TypeError("fetch failed");
  });
  await expect(fetchContent("2026.12.0")).rejects.toMatchObject({
    name: "ApiError",
    status: 0,
    message: "Can't load the unit data.",
  });
});

test("a version name cannot reach another path", () => {
  expect(isVersionName("2026.12.0")).toBe(true);
  expect(isVersionName("x/../../api/me")).toBe(false);
  expect(isVersionName("a..b")).toBe(false);
  expect(isVersionName("")).toBe(false);
});

const reply = (body: string, type: string) => async () =>
  new Response(body, { headers: { "content-type": type } });

test("an HTML reply (the SPA fallback) is not found", async () => {
  vi.stubGlobal("fetch", reply("<html>", "text/html"));
  await expect(fetchContent("x")).rejects.toMatchObject({ status: 404 });
});

test("a JSON-typed body that does not parse is unavailable", async () => {
  vi.stubGlobal("fetch", reply("{oops", "application/json"));
  await expect(fetchContent("x")).rejects.toMatchObject({ status: 0, code: "unavailable" });
});

const arrays = {
  units: [],
  faction_cards: [],
  tactical_cards: [],
  creep_cards: [],
  virus_cards: [],
  deployment_cards: [],
  mission_cards: [],
  maps: [],
};
const body = (patch: Record<string, unknown> = {}) => ({
  rules_version: "2026.12.0",
  ...arrays,
  ...patch,
});

test("content that is what was asked for passes", () => {
  const good = body();
  expect(contentDataOf(good, "2026.12.0")).toBe(good);
});

test("content of another version is refused", () => {
  expect(contentDataOf(body(), "2027.1.0")).toBeNull();
  expect(contentDataOf(body({ rules_version: undefined }), "2026.12.0")).toBeNull();
});

test("content with a missing or non-list table is refused", () => {
  const { units: _units, ...without } = body();
  expect(contentDataOf(without, "2026.12.0")).toBeNull();
  expect(contentDataOf(body({ mission_cards: {} }), "2026.12.0")).toBeNull();
  expect(contentDataOf(body({ maps: undefined }), "2026.12.0")).toBeNull();
});

test("a body that is not an object is refused", () => {
  for (const raw of [null, 3, "text", undefined]) expect(contentDataOf(raw, "x")).toBeNull();
});

test("a fetched body of the wrong version or shape is unavailable", async () => {
  for (const wrong of [body({ rules_version: "2025.1.0" }), body({ faction_cards: null }), null]) {
    vi.stubGlobal("fetch", reply(JSON.stringify(wrong), "application/json"));
    await expect(fetchContent("2026.12.0")).rejects.toMatchObject({
      status: 0,
      code: "unavailable",
      message: "Can't load the unit data.",
    });
  }
});

test("a fetched body that is the asked version is returned", async () => {
  vi.stubGlobal("fetch", reply(JSON.stringify(body()), "application/json"));
  expect(await fetchContent("2026.12.0")).toMatchObject({ rules_version: "2026.12.0" });
});
