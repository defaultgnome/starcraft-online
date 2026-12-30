import type { UnitProfileId } from "../../gen/data";

/** The image a Unit's Base shows, or undefined for the plain filled Base. */
export type UnitImageLookup = (profile: UnitProfileId, siege_mode: boolean) => string | undefined;

/**
 * A lookup over image files named `<profile_id>.webp`, or `<profile_id>.siege.webp` for the Siege
 * Mode look. `files` maps each file's path to its URL.
 */
export function unitImages(files: Record<string, string>): UnitImageLookup {
  const urls = new Map<string, string>();
  // Keyed apart so a lookup, made for every Unit on every paint, builds no string.
  const sieged = new Map<string, string>();
  for (const [path, url] of Object.entries(files)) {
    const name = path.slice(path.lastIndexOf("/") + 1, -".webp".length);
    if (name.endsWith(".siege")) sieged.set(name.slice(0, -".siege".length), url);
    else urls.set(name, url);
  }
  return (profile, siege_mode) =>
    (siege_mode ? sieged.get(profile) : undefined) ?? urls.get(profile);
}

/** The committed images. A file added to `unit-images/` is picked up by the next build. */
export const unitImageUrl: UnitImageLookup = unitImages(
  import.meta.glob<string>("./unit-images/*.webp", {
    eager: true,
    import: "default",
    query: "?url&no-inline",
  }),
);
