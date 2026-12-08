import { describe, expect, it } from "vitest";
import seed_text from "../src/fixtures/map_seed.zon?raw";
import { map_file_bytes_max } from "../src/maps/zon-lexer";
import { handleMapRequest, type MapRequest, type MapStore } from "./map-files-handler";

function memoryStore(): MapStore & { files: Map<string, { text: string; etag: string }> } {
  const files = new Map<string, { text: string; etag: string }>();
  let clock = 0;
  return {
    files,
    async list() {
      return [...files.keys()].sort();
    },
    async read(name) {
      return files.get(name) ?? null;
    },
    async write(name, text) {
      clock += 1;
      const entry = { text, etag: String(clock) };
      files.set(name, entry);
      return { etag: entry.etag };
    },
  };
}

function request(method: string, path: string, extra: Partial<MapRequest> = {}): MapRequest {
  return { method, path, if_match: null, if_none_match: null, body: "", ...extra };
}

describe("map file handler", () => {
  it("lists names sorted", async () => {
    const store = memoryStore();
    await store.write("b", "x");
    await store.write("a", "x");
    const response = await handleMapRequest(store, request("GET", "/__dev/maps"));
    expect(response.status).toBe(200);
    expect(JSON.parse(response.body)).toEqual({ files: ["a", "b"] });
  });

  it("reads a file with its etag, or 404", async () => {
    const store = memoryStore();
    await store.write("seed", seed_text);
    const found = await handleMapRequest(store, request("GET", "/__dev/maps/seed"));
    expect(found).toMatchObject({ status: 200, body: seed_text, etag: "1" });
    const missing = await handleMapRequest(store, request("GET", "/__dev/maps/none"));
    expect(missing.status).toBe(404);
  });

  it("refuses names that could leave the folder", async () => {
    const store = memoryStore();
    for (const path of [
      "/__dev/maps/../x",
      "/__dev/maps/..%2Fx",
      "/__dev/maps/A",
      "/__dev/maps/a.zon",
    ]) {
      const response = await handleMapRequest(
        store,
        request("PUT", path, { body: seed_text, if_none_match: "*" }),
      );
      expect(response.status, path).toBe(400);
    }
    expect(store.files.size).toBe(0);
  });

  it("refuses unparseable text with line and column", async () => {
    const store = memoryStore();
    const response = await handleMapRequest(
      store,
      request("PUT", "/__dev/maps/bad", { body: ".{\n  .oops = 1,\n}" }),
    );
    expect(response.status).toBe(400);
    expect(response.body).toMatch(/^2:3 unknown field \.oops/);
    expect(store.files.size).toBe(0);
  });

  it("creates with If-None-Match, then 412 on a second create", async () => {
    const store = memoryStore();
    const put = request("PUT", "/__dev/maps/seed", { body: seed_text, if_none_match: "*" });
    const first = await handleMapRequest(store, put);
    expect(first.status).toBe(200);
    expect(JSON.parse(first.body)).toEqual({ etag: "1" });
    expect((await handleMapRequest(store, put)).status).toBe(412);
  });

  it("409 when the etag differs, 200 when it matches", async () => {
    const store = memoryStore();
    await store.write("seed", seed_text);
    const stale = request("PUT", "/__dev/maps/seed", { body: seed_text, if_match: "0" });
    expect((await handleMapRequest(store, stale)).status).toBe(409);
    const fresh = request("PUT", "/__dev/maps/seed", { body: seed_text, if_match: "1" });
    const ok = await handleMapRequest(store, fresh);
    expect(ok.status).toBe(200);
    expect(JSON.parse(ok.body)).toEqual({ etag: "2" });
  });

  it("428 for a write with no precondition", async () => {
    const store = memoryStore();
    await store.write("seed", seed_text);
    const bare = request("PUT", "/__dev/maps/seed", { body: seed_text });
    expect((await handleMapRequest(store, bare)).status).toBe(428);
    expect(store.files.get("seed")?.etag).toBe("1");
  });

  it("413 for a body over 1 MiB", async () => {
    const store = memoryStore();
    const body = " ".repeat(map_file_bytes_max + 1);
    expect(
      (
        await handleMapRequest(
          store,
          request("PUT", "/__dev/maps/big", { body, if_none_match: "*" }),
        )
      ).status,
    ).toBe(413);
  });

  it("405 for other methods", async () => {
    const store = memoryStore();
    expect((await handleMapRequest(store, request("DELETE", "/__dev/maps/seed"))).status).toBe(405);
    expect((await handleMapRequest(store, request("POST", "/__dev/maps"))).status).toBe(405);
  });

  it("404 outside the mount", async () => {
    const response = await handleMapRequest(memoryStore(), request("GET", "/__dev/mapsx"));
    expect(response.status).toBe(404);
  });
});
