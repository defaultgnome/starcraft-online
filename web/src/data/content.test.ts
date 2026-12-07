import { afterEach, expect, test, vi } from "vitest";
import { fetchContent } from "./content";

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
