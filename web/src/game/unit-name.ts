import type { ContentData } from "../gen/data";

/** The printed name of a Unit's profile; the id itself if the content has none. */
export function profileName(content: ContentData, profile: string): string {
  return content.units.find((other) => other.id === profile)?.name ?? profile;
}
