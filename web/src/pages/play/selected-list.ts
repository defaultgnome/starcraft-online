import { byId } from "../../data/ids";
import { createSignal } from "solid-js";
import { useLists } from "../../data/queries";
import type { ArmyList, TableSettings } from "../../gen/api";
import { useContentData } from "../../data/content";
import { mapScale } from "./map-choice";
import { listsFor, type MapFit } from "./table-view";

// The account settings have no selected-list field: this choice stays on the device.
const storage_key = "sc.list";
const [chosen_id, setChosenId] = createSignal(stored());

/**
 * `selected`: the chosen List, else the first playable one, else `null`. Never an unplayable
 * List, nor, given a table's settings, one that table does not offer.
 */
export function useSelectedList() {
  const lists = useLists();
  const content = useContentData();
  const offered = (all: readonly ArmyList[], table?: Pick<TableSettings, "limits" | "map">) => {
    if (!table) return [...all];
    const data = content.data;
    const map = data?.maps.find((each) => each.id === table.map);
    const scale = data && map ? mapScale(map, data.deployment_cards) : null;
    const cards = [...(data?.mission_cards ?? []), ...(data?.deployment_cards ?? [])];
    const fit: MapFit | undefined = scale
      ? { scale, of: (id) => cards.find((card) => card.id === id)?.engagement_scale }
      : undefined;
    return listsFor(all, table.limits, fit);
  };
  return {
    lists,
    /** The lists a table offers; at a Custom table, those of its map's scale. */
    offered,
    selected: (table?: Pick<TableSettings, "limits" | "map">): ArmyList | null => {
      const all = lists.data ?? [];
      const playable = offered(all, table).filter((list) => list.playable);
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
