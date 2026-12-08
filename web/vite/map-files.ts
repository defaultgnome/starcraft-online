/// <reference types="node" />
// Vite dev-server plugin: lists, reads and writes `data/maps/*.zon` for the map builder page.
// Dev only (`apply: "serve"`); a production or preview build has no such endpoint.
import { mkdir, readdir, readFile, rename, stat, writeFile } from "node:fs/promises";
import type { IncomingMessage, ServerResponse } from "node:http";
import path from "node:path";
import type { Plugin } from "vite";
import { map_files_path } from "../src/maps/files.ts";
import { map_file_bytes_max } from "../src/maps/zon-lexer.ts";
import { handleMapRequest, type MapRequest, type MapStore } from "./map-files-handler.ts";

export function mapFiles(): Plugin {
  return {
    name: "map-files",
    apply: "serve",
    configureServer(server) {
      const folder = path.resolve(server.config.root, "../data/maps");
      const store = folderStore(folder);
      server.middlewares.use(map_files_path, (request, response, next) => {
        serve(store, request, response).catch(next);
      });
    },
  };
}

function folderStore(folder: string): MapStore {
  const file = (name: string): string => path.join(folder, `${name}.zon`);
  return {
    async list() {
      const entries = await readdir(folder);
      return entries
        .filter((entry) => entry.endsWith(".zon"))
        .map((entry) => entry.slice(0, -".zon".length))
        .sort();
    },
    async read(name) {
      try {
        const [text, info] = await Promise.all([readFile(file(name), "utf8"), stat(file(name))]);
        return { text, etag: String(info.mtimeMs) };
      } catch (failure) {
        if ((failure as NodeJS.ErrnoException).code === "ENOENT") return null;
        throw failure;
      }
    },
    async write(name, text) {
      await mkdir(folder, { recursive: true });
      const temporary = `${file(name)}.tmp`;
      await writeFile(temporary, text, "utf8");
      await rename(temporary, file(name));
      return { etag: String((await stat(file(name))).mtimeMs) };
    },
  };
}

class BodyTooLarge extends Error {}

/** Reads at most `limit` bytes; one more byte than `limit` is enough to reject. */
function readBody(request: IncomingMessage, limit: number): Promise<string> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let total = 0;
    request.on("data", (chunk: Buffer) => {
      total += chunk.length;
      if (total > limit) {
        reject(new BodyTooLarge());
        request.destroy();
        return;
      }
      chunks.push(chunk);
    });
    request.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
    request.on("error", reject);
  });
}

function header(request: IncomingMessage, name: string): string | null {
  const value = request.headers[name];
  return typeof value === "string" ? value : null;
}

async function serve(
  store: MapStore,
  request: IncomingMessage,
  response: ServerResponse,
): Promise<void> {
  let body = "";
  try {
    body = await readBody(request, map_file_bytes_max * 4);
  } catch (failure) {
    if (!(failure instanceof BodyTooLarge)) throw failure;
    response.statusCode = 413;
    response.end("map file is larger than 1 MiB");
    return;
  }
  const url = new URL(
    (request as { originalUrl?: string }).originalUrl ?? request.url ?? "/",
    "http://localhost",
  );
  const map_request: MapRequest = {
    method: request.method ?? "GET",
    path: url.pathname,
    if_match: header(request, "if-match"),
    if_none_match: header(request, "if-none-match"),
    body,
  };
  const result = await handleMapRequest(store, map_request);
  response.statusCode = result.status;
  response.setHeader("Content-Type", `${result.content_type}; charset=utf-8`);
  response.setHeader("Cache-Control", "no-store");
  if (result.etag !== undefined) response.setHeader("ETag", result.etag);
  response.end(result.body);
}
