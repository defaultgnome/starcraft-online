import { mkdtemp, rm } from "node:fs/promises";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterAll, beforeAll, expect, it } from "vitest";
import { map_art_bytes_max } from "../src/maps/files";
import { serveArt } from "./map-files";

let folder = "";
let server: Server;
let base = "";

beforeAll(async () => {
  folder = await mkdtemp(path.join(tmpdir(), "map-art-"));
  server = createServer((request, response) => {
    serveArt(folder, request, response).catch(() => {
      response.statusCode = 500;
      response.end();
    });
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

afterAll(async () => {
  await new Promise((resolve) => server.close(resolve));
  await rm(folder, { recursive: true, force: true });
});

it("refuses a bad picture name", async () => {
  expect((await fetch(`${base}/..%2Fseed.zon`)).status).toBe(400);
  expect((await fetch(`${base}/rock.gif`, { method: "PUT", body: "x" })).status).toBe(400);
});

it("refuses a picture over the cap", async () => {
  const body = new Uint8Array(map_art_bytes_max + 1);
  expect((await fetch(`${base}/big.png`, { method: "PUT", body })).status).toBe(413);
});

it("reads back the bytes it wrote, typed by extension", async () => {
  const bytes = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0, 255]);
  expect((await fetch(`${base}/rock.png`, { method: "PUT", body: bytes })).status).toBe(200);
  const response = await fetch(`${base}/rock.png`);
  expect(response.status).toBe(200);
  expect(response.headers.get("content-type")).toBe("image/png");
  expect(new Uint8Array(await response.arrayBuffer())).toEqual(bytes);
  expect((await fetch(`${base}/gone.png`)).status).toBe(404);
});
