import { createSignal, untrack } from "solid-js";
import { customStart } from "../../engine/custom-start";
import type { Engine } from "../../engine/engine";
import type { ArmyList, Faction, ListInput } from "../../gen/api";
import type { ContentData, FactionCardId } from "../../gen/data";
import { faction } from "../../theme";
import { repairedCards, limitsForChoice, type ScaleChoice } from "./list-limits";
import { inputOf, listCheck } from "./list-math";

const no_cards = { faction_card: null, tactical_cards: [], creep_card: null, virus_card: null };

/** The list being edited, and the changes that touch more than one of its fields. */
export function useDraft(
  list: ArmyList | undefined,
  content: ContentData,
  engine: () => Engine | null,
) {
  const initial = untrack((): ListInput => {
    if (list) return inputOf(list);
    const empty = { name: "", units: [], ...no_cards, mission_cards: [], deployment_cards: [] };
    return { ...empty, faction: faction(), limits: { scale: "standard" } };
  });
  const [draft, setDraft] = createSignal(initial);
  const [saved, setSaved] = createSignal(JSON.stringify(initial));
  const [next_faction, setNextFaction] = createSignal<Faction | null>(null);
  const edit = (patch: Partial<ListInput>) => setDraft((current) => ({ ...current, ...patch }));

  return {
    draft,
    edit,
    dirty: () => JSON.stringify(draft()) !== saved(),
    markSaved: (sent: ListInput) => setSaved(JSON.stringify(sent)),
    // Cards of another scale are taken out; under Custom limits the cards keep one scale.
    changeLimits: (choice: ScaleChoice) => {
      const limits = limitsForChoice(choice, draft().limits, customStart(draft().limits, engine()));
      const { mission_cards, deployment_cards } = draft();
      edit({
        limits,
        ...repairedCards(
          mission_cards,
          content.mission_cards,
          deployment_cards,
          content.deployment_cards,
          limits,
        ),
      });
    },
    /** Asks first when the change would remove something. */
    changeFaction: (value: Faction) => {
      const { units, faction_card, tactical_cards, creep_card, virus_card } = draft();
      const chosen = units.length + tactical_cards.length;
      if (chosen > 0 || faction_card || creep_card || virus_card) setNextFaction(value);
      else edit({ faction: value });
    },
    // R-012 is the engine's. Before it loads the Creep and Virus Cards stay; the check flags them.
    changeFactionCard: (id: FactionCardId) => {
      const next = { ...draft(), faction_card: id };
      const check = listCheck(engine(), next, content.rules_version).check;
      edit({
        faction_card: id,
        creep_card: check?.report.creep_card_wanted === false ? null : next.creep_card,
        virus_card: check?.report.virus_card_wanted === false ? null : next.virus_card,
      });
    },
    askingFaction: () => next_faction() !== null,
    keepFaction: () => setNextFaction(null),
    confirmFaction: () => {
      const value = next_faction();
      if (value) edit({ faction: value, units: [], ...no_cards });
      setNextFaction(null);
    },
  };
}

export type Draft = ReturnType<typeof useDraft>;
