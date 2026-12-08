import { settings, updateSettings } from "./data/settings";
import type { Faction } from "./gen/data";

export { pickRandomFaction } from "./ui/values";

/** The one faction store: `settings().theme`, painted on <html> by the settings module. */
export const faction = (): Faction => settings().theme;

export function setFaction(next: Faction): void {
  updateSettings({ theme: next });
}
