import { createSignal } from "solid-js";
import type { Faction } from "./gen/data";
import { parseFaction } from "./ui/values";

export { pickRandomFaction } from "./ui/values";

const STORAGE_KEY = "sc.faction";

const initial = parseFaction(localStorage.getItem(STORAGE_KEY));
const [faction, setSignal] = createSignal<Faction>(initial, { ownedWrite: true });
paint(initial);

export { faction };

export function setFaction(next: Faction): void {
  setSignal(() => next);
  paint(next);
}

// On <html> so dialogs, popovers and body inherit the tokens.
function paint(next: Faction): void {
  document.documentElement.className = `sc ${next}`;
  localStorage.setItem(STORAGE_KEY, next);
}
