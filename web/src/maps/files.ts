// Browser client for the dev map-file endpoint (`web/vite/map-files.ts`), served by `pnpm dev`
// only. Reads and writes `data/maps/<name>.zon`.

export const map_files_path = "/__dev/maps";

export interface MapFileText {
  text: string;
  etag: string;
}

/** `status` 0: the server could not be reached. */
export class MapFilesError extends Error {
  readonly status: number;

  constructor(message: string, status: number) {
    super(message);
    this.status = status;
  }
}

// Windows opens these as devices whatever the extension, so `con.zon` is not a file.
const reserved_device_names = /^(con|prn|aux|nul|com[1-9]|lpt[1-9])$/;

export function isMapFileName(name: string): boolean {
  return /^[a-z0-9_]{1,64}$/.test(name) && !reserved_device_names.test(name);
}

/** "Dust Bowl" -> "dust_bowl". May return "" when nothing usable is left. */
export function mapFileName(display_name: string): string {
  const folded = display_name
    .normalize("NFKD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "_")
    .replace(/^_+|_+$/g, "");
  return folded.slice(0, 64).replace(/_+$/, "");
}

/** Map pictures (piece textures, backgrounds) in `data/maps/art/`, named by `MapTerrain.art`. */
export const map_art_path = "/__dev/map-art";
export const map_art_bytes_max = 8 * 1024 * 1024;

const art_extension = /^(png|jpg|webp)$/;

export function isMapArtName(name: string): boolean {
  const [stem = "", extension = "", ...rest] = name.split(".");
  return rest.length === 0 && isMapFileName(stem) && art_extension.test(extension);
}

/** "Rocky Ground.PNG" -> "rocky_ground.png"; null for a name or format the server refuses. */
export function mapArtName(upload_name: string): string | null {
  const dot = upload_name.lastIndexOf(".");
  const extension = upload_name
    .slice(dot + 1)
    .toLowerCase()
    .replace(/^jpeg$/, "jpg");
  const name = `${mapFileName(upload_name.slice(0, Math.max(dot, 0)))}.${extension}`;
  return isMapArtName(name) ? name : null;
}

export function mapArtUrl(name: string): string {
  return `${map_art_path}/${encodeURIComponent(name)}`;
}

/** Writes the picture under the name `mapArtName` gives it, replacing one of the same name. */
export async function uploadMapArt(file: File): Promise<string> {
  const name = mapArtName(file.name);
  if (name === null) throw new MapFilesError("pictures are .png, .jpg or .webp", 400);
  await send(mapArtUrl(name), { method: "PUT", body: file });
  return name;
}

export async function listMapFiles(): Promise<string[]> {
  const response = await send(map_files_path, { method: "GET" });
  const body: unknown = JSON.parse(await response.text());
  const files = typeof body === "object" && body !== null ? (body as { files?: unknown }).files : 0;
  if (!Array.isArray(files) || !files.every((file) => typeof file === "string")) {
    throw new MapFilesError("the map file list is malformed", response.status);
  }
  return files as string[];
}

export async function readMapFile(name: string): Promise<MapFileText> {
  const response = await send(`${map_files_path}/${encodeURIComponent(name)}`, { method: "GET" });
  return { text: await response.text(), etag: response.headers.get("ETag") ?? "" };
}

/** `etag` null creates the file and fails with status 412 if it exists. */
export async function writeMapFile(
  name: string,
  text: string,
  etag: string | null,
): Promise<{ etag: string }> {
  const condition: Record<string, string> =
    etag === null ? { "If-None-Match": "*" } : { "If-Match": etag };
  const response = await send(`${map_files_path}/${encodeURIComponent(name)}`, {
    method: "PUT",
    headers: { "Content-Type": "text/plain", ...condition },
    body: text,
  });
  const body: unknown = JSON.parse(await response.text());
  const written = typeof body === "object" && body !== null ? (body as { etag?: unknown }) : {};
  if (typeof written.etag !== "string") {
    throw new MapFilesError("the save reply is malformed", response.status);
  }
  return { etag: written.etag };
}

/** Rejects with `MapFilesError` for a network failure or any non-2xx status. */
async function send(url: string, init: RequestInit): Promise<Response> {
  let response: Response;
  try {
    response = await fetch(url, init);
  } catch (cause) {
    throw new MapFilesError(`cannot reach the dev server: ${String(cause)}`, 0);
  }
  if (!response.ok) {
    const detail = (await response.text()).slice(0, 300);
    throw new MapFilesError(detail === "" ? `HTTP ${response.status}` : detail, response.status);
  }
  return response;
}
