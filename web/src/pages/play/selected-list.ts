import { byId } from "../../data/ids";
import { createSignal } from "solid-js";
import { useLists } from "../../data/queries";
import type { ArmyList, Limits } from "../../gen/api";
import { listsFor } from "./table-view";

// The account settings have no selected-list field: this choice stays on the device.
const storage_key = "sc.list";
const [chosen_id, setChosenId] = createSignal(stored());

/**
 * `selected`: the chosen List, else the first playable one, else `null`. Never an unplayable
 * List, nor, given a table's `limits`, one that table does not offer.
 */
export function useSelectedList() {
  const lists = useLists();
  return {
    lists,
    selected: (limits?: Limits): ArmyList | null => {
      const all = lists.data ?? [];
      const offered = limits ? listsFor(all, limits) : all;
      const playable = offered.filter((list) => list.playable);
      return byId(playable, chosen_id()) ?? playable[0] ?? null;
    },
    choose: (id: number) => {
      setChosenId(id);
      try {
        localStorage.setItem(storage_key, String(id));
      } catch {
        // Storage blocked: the choice still holds in this tab.
      }
    },
  };
}

function stored(): number {
  try {
    return Number(localStorage.getItem(storage_key));
  } catch {
    return 0;
  }
}
