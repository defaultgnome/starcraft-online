import { afterEach, expect, test, vi } from "vitest";
import { fetchContent, isVersionName } from "./content";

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
