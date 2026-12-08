// The request logic of the dev map-file server, free of Node and Vite so tests can drive it.
import { isMapFileName, map_files_path } from "../src/maps/files.ts";
import { map_file_bytes_max } from "../src/maps/zon-lexer.ts";
import { parseMapZon } from "../src/maps/zon-parse.ts";

export interface MapStore {
  list(): Promise<string[]>;
  read(name: string): Promise<{ text: string; etag: string } | null>;
  /** Atomic: temp file, then rename. */
  write(name: string, text: string): Promise<{ etag: string }>;
}

export interface MapRequest {
  method: string;
  /** Path below the mount point's origin, e.g. `/__dev/maps/seed`. */
  path: string;
  if_match: string | null;
  if_none_match: string | null;
  body: string;
}

export interface MapResponse {
  status: number;
  content_type: "application/json" | "text/plain";
  body: string;
  etag?: string;
}

export async function handleMapRequest(store: MapStore, request: MapRequest): Promise<MapResponse> {
  const rest = request.path.startsWith(map_files_path)
    ? request.path.slice(map_files_path.length)
    : null;
  if (rest === null || (rest !== "" && !rest.startsWith("/"))) return text(404, "not found");
  const name = rest.slice(1);
  if (name === "") return handleList(store, request);
  if (!isMapFileName(name)) return text(400, "map file names are lowercase letters, digits, _");
  if (request.method === "GET") return handleRead(store, name);
  if (request.method === "PUT") return handleWrite(store, name, request);
  return text(405, "method not allowed");
}

function text(status: number, body: string, etag?: string): MapResponse {
  return etag === undefined
    ? { status, content_type: "text/plain", body }
    : { status, content_type: "text/plain", body, etag };
}

async function handleList(store: MapStore, request: MapRequest): Promise<MapResponse> {
  if (request.method !== "GET") return text(405, "method not allowed");
  const files = await store.list();
  return { status: 200, content_type: "application/json", body: JSON.stringify({ files }) };
}

async function handleRead(store: MapStore, name: string): Promise<MapResponse> {
  const file = await store.read(name);
  if (file === null) return text(404, `no map file ${name}`);
  return text(200, file.text, file.etag);
}

async function handleWrite(
  store: MapStore,
  name: string,
  request: MapRequest,
): Promise<MapResponse> {
  if (request.body.length > map_file_bytes_max) return text(413, "map file is larger than 1 MiB");
  const parsed = parseMapZon(request.body);
  if (!parsed.ok) {
    const { line, column, message } = parsed.error;
    return text(400, `${line}:${column} ${message}`);
  }
  if (request.if_match === null && request.if_none_match === null) {
    return text(428, "send If-Match (overwrite) or If-None-Match: * (create)");
  }
  const existing = await store.read(name);
  if (request.if_none_match === "*" && existing !== null) {
    return text(412, `map file ${name} already exists`);
  }
  if (request.if_match !== null && existing?.etag !== request.if_match) {
    return text(409, `map file ${name} changed on disk; reload it`);
  }
  const written = await store.write(name, request.body);
  return {
    status: 200,
    content_type: "application/json",
    body: JSON.stringify({ etag: written.etag }),
    etag: written.etag,
  };
}
