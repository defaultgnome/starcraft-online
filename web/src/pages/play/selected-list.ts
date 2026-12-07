import { createSignal } from "solid-js";
import { useLists } from "../../data/queries";
import type { ArmyList } from "../../gen/api";

// The account settings have no selected-list field: this choice stays on the device.
const storage_key = "sc.list";
const [chosen_id, setChosenId] = createSignal(stored());

/** The chosen List, else the first one, else `null`. */
export function useSelectedList() {
  const lists = useLists();
  return {
    lists,
    selected: (): ArmyList | null =>
      lists.data?.find((list) => list.id === chosen_id()) ?? lists.data?.[0] ?? null,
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
