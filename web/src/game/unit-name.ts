import { byId, nameOf } from "../data/ids";
import type { ContentData } from "../gen/data";
import type { GameView, Unit } from "../gen/engine";

/** A Unit in `view` by its name and statuses; "a Unit" when the view has none with that id. */
export function unitName(content: ContentData, view: GameView, unit: number | null): string {
  const found = byId(view.units, unit);
  return found?.profile === undefined ? "a Unit" : unitLabel(content, found);
}

/** The printed name of a Unit's profile; the id itself if the content has none. */
export function profileName(content: ContentData, profile: string): string {
  return nameOf(content.units, profile) ?? profile;
}

/** The parts of a Unit its name shows. */
export type NamedUnit = Pick<Unit, "profile" | "statuses"> & Partial<Pick<Unit, "effects">>;

/** Effect sources that mean "stimmed"; a new stim ability goes here. */
const stim_sources: readonly string[] = ["stimpack", "super_stimpack", "commando_stimpack"];

/** The statuses a name shows, in reading order: burrowed, sieged, stimmed, infested. */
export function statusWords(unit: Partial<NamedUnit>): string[] {
  const words: string[] = [];
  if (unit.statuses?.burrowed) words.push("burrowed");
  if (unit.statuses?.siege_mode) words.push("sieged");
  if (unit.effects?.some((e) => stim_sources.includes(e.source))) words.push("stimmed");
  if (unit.statuses?.infestation) words.push("infested");
  return words;
}

/** "Zergling (burrowed)": the printed name, then its statuses in brackets (#22). */
export function nameWithStatus(name: string, unit: Partial<NamedUnit>): string {
  const words = statusWords(unit);
  return words.length === 0 ? name : `${name} (${words.join(", ")})`;
}

/**
 * The name a Unit is shown by: its profile's printed name plus its statuses.
 *
 * Art, when it exists: `<profile_id>` and, for a Unit that can burrow, `<profile_id>_burrowed`.
 * Neither exists yet, so the board draws a faded dashed placeholder for a burrowed Model.
 */
export function unitLabel(content: ContentData, unit: NamedUnit): string {
  return nameWithStatus(profileName(content, unit.profile), unit);
}
