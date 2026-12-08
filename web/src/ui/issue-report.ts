// Where players report problems: new issues on the project's GitHub repository.
import type { Faction } from "../gen/data";
import { FACTION_NAMES } from "./values";

export const new_issue_url = "https://github.com/defaultgnome/starcraft-online/issues/new";

/** A new issue already filled in with the Unit Card whose data is wrong. */
export function dataErrorUrl(faction: Faction, unit_name: string): string {
  const name = FACTION_NAMES[faction];
  const query = new URLSearchParams({
    title: `Data error: ${unit_name} (${name})`,
    body: `Faction: ${name}\nUnit: ${unit_name}\n\nWhat is wrong:\n`,
  });
  return `${new_issue_url}?${query}`;
}
