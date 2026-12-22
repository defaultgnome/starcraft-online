// The cards a list holds of one step, for "Your list". Units have their own rows.
import { byId, nameOf } from "../../data/ids";
import type { ListInput } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { Step } from "./list-issues";

export interface Picked {
  /** Stable across edits of the draft, so a row keeps its element and the focus. */
  id: string;
  name: string;
  line: string;
  /** The change that takes it out of the list. */
  without: Partial<ListInput>;
}

export function pickedIn(step: Step, draft: ListInput, content: ContentData): Picked[] {
  if (step === "pregame") return draftCards(draft, content);
  if (step === "faction") return factionCards(draft, content);
  if (step === "tactical") return tacticalCards(draft, content);
  return [];
}

/** How many rows "Your list" has for the step. */
export function heldIn(step: Step, draft: ListInput, content: ContentData): number {
  return step === "units" ? draft.units.length : pickedIn(step, draft, content).length;
}

function draftCards(draft: ListInput, content: ContentData): Picked[] {
  const missions = draft.mission_cards.map((id) => ({
    id,
    name: nameOf(content.mission_cards, id) ?? id,
    line: "Mission",
    without: { mission_cards: draft.mission_cards.filter((each) => each !== id) },
  }));
  const deployments = draft.deployment_cards.map((id) => ({
    id,
    name: nameOf(content.deployment_cards, id) ?? id,
    line: "Deployment",
    without: { deployment_cards: draft.deployment_cards.filter((each) => each !== id) },
  }));
  return [...missions, ...deployments];
}

function factionCards(draft: ListInput, content: ContentData): Picked[] {
  const picked: Picked[] = [];
  const { faction_card, creep_card, virus_card } = draft;
  if (faction_card) {
    const name = nameOf(content.faction_cards, faction_card);
    // A Creep or Virus Card goes with the Faction Card that took it.
    const without = { faction_card: null, creep_card: null, virus_card: null };
    picked.push({ id: faction_card, name: name ?? faction_card, line: "Faction", without });
  }
  if (creep_card) {
    const name = nameOf(content.creep_cards, creep_card);
    picked.push({
      id: creep_card,
      name: name ?? creep_card,
      line: "Creep",
      without: { creep_card: null },
    });
  }
  if (virus_card) {
    const name = nameOf(content.virus_cards, virus_card);
    picked.push({
      id: virus_card,
      name: name ?? virus_card,
      line: "Virus",
      without: { virus_card: null },
    });
  }
  return picked;
}

function tacticalCards(draft: ListInput, content: ContentData): Picked[] {
  return [...new Set(draft.tactical_cards)].map((id) => {
    const card = byId(content.tactical_cards, id);
    const copies = draft.tactical_cards.filter((each) => each === id).length;
    return {
      id,
      name: `${card?.name ?? id} ×${copies}`,
      line: `${(card?.cost_gas ?? 0) * copies} gas`,
      without: { tactical_cards: draft.tactical_cards.filter((each) => each !== id) },
    };
  });
}
