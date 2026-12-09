// Vite dev-server plugin: lists, reads and writes `data/maps/*.zon` for the map builder page.
// Dev only (`apply: "serve"`); a production or preview build has no such endpoint.
import { randomUUID } from "node:crypto";
import { mkdir, readdir, readFile, rename, stat, unlink, writeFile } from "node:fs/promises";
import type { IncomingMessage, ServerResponse } from "node:http";
import path from "node:path";
import type { Plugin } from "vite";
import {
  isMapArtName,
  isMapFileName,
  map_art_bytes_max,
  map_art_path,
  map_files_path,
} from "../src/maps/files.ts";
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
      const art_folder = path.join(folder, "art");
      server.middlewares.use(map_art_path, (request, response, next) => {
        serveArt(art_folder, request, response).catch(next);
      });
    },
  };
}

const art_types: Record<string, string> = {
  png: "image/png",
  jpg: "image/jpeg",
  webp: "image/webp",
};

/** `GET|PUT /__dev/map-art/<name>`: the picture's bytes, as is. */
export async function serveArt(
  folder: string,
  request: IncomingMessage,
  response: ServerResponse,
): Promise<void> {
  // No decoding: valid names are [a-z0-9_] plus an extension, which never need escapes.
  const name = (request.url ?? "/").split("?")[0]?.slice(1) ?? "";
  const answer = (status: number, body: string | Buffer, type = "text/plain; charset=utf-8") => {
    response.statusCode = status;
    response.setHeader("Content-Type", type);
    response.setHeader("Cache-Control", "no-store");
    response.end(body);
  };
  if (!isMapArtName(name)) return answer(400, "picture names are a-z0-9_ with .png/.jpg/.webp");
  const file = path.join(folder, name);
  const type = art_types[name.slice(name.lastIndexOf(".") + 1)] ?? "application/octet-stream";
  if (request.method === "GET") {
    try {
      return answer(200, await readFile(file), type);
    } catch (failure) {
      if ((failure as NodeJS.ErrnoException).code === "ENOENT") return answer(404, "no picture");
      throw failure;
    }
  }
  if (request.method !== "PUT") return answer(405, "method not allowed");
  let bytes: Buffer;
  try {
    bytes = await readBytes(request, map_art_bytes_max);
  } catch (failure) {
    if (!(failure instanceof BodyTooLarge)) throw failure;
    response.setHeader("Connection", "close");
    response.once("finish", () => request.destroy());
    return answer(413, "picture is larger than 8 MiB");
  }
  await mkdir(folder, { recursive: true });
  const temporary = path.join(folder, `${name}.${randomUUID()}.tmp`);
  try {
    await writeFile(temporary, bytes);
    await renameWithRetry(temporary, file);
  } catch (failure) {
    await unlink(temporary).catch(() => undefined);
    throw failure;
  }
  answer(200, "{}", "application/json");
}

function folderStore(folder: string): MapStore {
  const file = (name: string): string => path.join(folder, `${name}.zon`);
  return {
    async list() {
      const entries = await readdir(folder);
      return entries
        .filter((entry) => entry.endsWith(".zon"))
        .map((entry) => entry.slice(0, -".zon".length))
        .filter(isMapFileName)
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
      // A name no `.zon` listing matches, unique per save so concurrent saves cannot collide.
      const temporary = path.join(folder, `${name}.${randomUUID()}.tmp`);
      try {
        await writeFile(temporary, text, "utf8");
        await renameWithRetry(temporary, file(name));
      } catch (failure) {
        await unlink(temporary).catch(() => undefined);
        throw failure;
      }
      return { etag: String((await stat(file(name))).mtimeMs) };
    },
  };
}

/** Soft limit: Windows briefly locks a file an editor or scanner has open. */
const rename_attempts_max = 5;
const rename_retry_ms = 40;

async function renameWithRetry(from: string, to: string): Promise<void> {
  for (let attempt = 1; ; attempt += 1) {
    try {
      return await rename(from, to);
    } catch (failure) {
      const code = (failure as NodeJS.ErrnoException).code;
      const busy = code === "EPERM" || code === "EBUSY";
      if (!busy || attempt >= rename_attempts_max) throw failure;
      await new Promise((resolve) => setTimeout(resolve, rename_retry_ms * attempt));
    }
  }
}

class BodyTooLarge extends Error {}

/** Reads at most `limit` bytes; one more byte than `limit` is enough to reject. */
function readBytes(request: IncomingMessage, limit: number): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let total = 0;
    request.on("data", (chunk: Buffer) => {
      total += chunk.length;
      if (total > limit) {
        chunks.length = 0;
        reject(new BodyTooLarge());
        return;
      }
      chunks.push(chunk);
    });
    request.on("end", () => resolve(Buffer.concat(chunks)));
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
    body = (await readBytes(request, map_file_bytes_max * 4)).toString("utf8");
  } catch (failure) {
    if (!(failure instanceof BodyTooLarge)) throw failure;
    // Answer first, then drop the rest of the upload; destroying earlier hides the 413.
    response.statusCode = 413;
    response.setHeader("Connection", "close");
    response.once("finish", () => request.destroy());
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
