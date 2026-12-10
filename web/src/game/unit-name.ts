import { byId, nameOf } from "../data/ids";
import type { ContentData } from "../gen/data";
import type { GameView } from "../gen/engine";

/** The printed name of a Unit in `view`; "a Unit" when the view has none with that id. */
export function unitName(content: ContentData, view: GameView, unit: number | null): string {
  const profile = byId(view.units, unit)?.profile;
  return profile === undefined ? "a Unit" : profileName(content, profile);
}

/** The printed name of a Unit's profile; the id itself if the content has none. */
export function profileName(content: ContentData, profile: string): string {
  return nameOf(content.units, profile) ?? profile;
}
