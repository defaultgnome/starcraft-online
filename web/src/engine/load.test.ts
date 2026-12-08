import { afterEach, expect, test, vi } from "vitest";
import { loadEngine } from "./load";

vi.mock("../../../zig-out/bin/engine.wasm?url", () => ({ default: "/engine.wasm" }));

afterEach(() => vi.unstubAllGlobals());

test("a failed load is an error, and the next call fetches again", async () => {
  vi.spyOn(console, "error").mockImplementation(() => undefined);
  const fetcher = vi.fn(async () => {
    throw new TypeError("fetch failed");
  });
  vi.stubGlobal("fetch", fetcher);
  await expect(loadEngine()).rejects.toThrow("Can't load the rules engine.");
  await expect(loadEngine()).rejects.toThrow("Can't load the rules engine.");
  expect(fetcher).toHaveBeenCalledTimes(2);
});

test("a body that is not wasm is a load failure", async () => {
  vi.spyOn(console, "error").mockImplementation(() => undefined);
  vi.stubGlobal("fetch", async () => new Response("<!doctype html>", { status: 200 }));
  await expect(loadEngine()).rejects.toThrow("Can't load the rules engine.");
});
