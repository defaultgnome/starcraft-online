import { For } from "solid-js";
import { Async } from "../../data/Async";
import type { ArmyList, TableSettings } from "../../gen/api";
import { paths } from "../../router";
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import { FactionMark } from "../../ui/FactionMark";
import { formatMinerals } from "../../ui/values";
import { EmptyState } from "../../ui/states";
import type { useSelectedList } from "./selected-list";

export function ListPicker(props: {
  open: boolean;
  onClose: () => void;
  picked: ReturnType<typeof useSelectedList>;
  onPick?: (list_id: number) => void;
  /** The table's limits and map: only lists it offers show. Absent: all lists. */
  table?: Pick<TableSettings, "limits" | "map">;
}) {
  const offered = (lists: ArmyList[]) => props.picked.offered(lists, props.table);
  const pick = (id: number) => {
    props.picked.choose(id);
    props.onPick?.(id);
    props.onClose();
  };
  return (
    <Dialog open={props.open} onClose={props.onClose} title="Choose a list">
      <Async
        query={props.picked.lists}
        empty={(lists) => offered(lists).length === 0}
        emptyView={
          <EmptyState
            title={props.table ? "No lists for this table" : "No lists yet"}
            action={
              <Button variant="cta" href={paths.lists()}>
                Build a list
              </Button>
            }
          />
        }
      >
        {(lists) => (
          <ul class="flex max-h-[50vh] flex-col gap-2.5 overflow-y-auto p-1">
            <For each={offered(lists())}>
              {(list) => (
                <li>
                  <button
                    type="button"
                    disabled={!list.playable}
                    class={[
                      "fr row w-full py-2 text-left",
                      { "is-sel": props.picked.selected(props.table)?.id === list.id },
                    ]}
                    aria-pressed={
                      props.picked.selected(props.table)?.id === list.id ? "true" : "false"
                    }
                    onClick={() => pick(list.id)}
                  >
                    <FactionMark faction={list.faction} size={28} />
                    <span class="rt min-w-0 flex-1 truncate">{list.name}</span>
                    <span class="tl text-[13px]">
                      {list.playable ? formatMinerals(list.minerals) : "Unplayable"}
                    </span>
                  </button>
                </li>
              )}
            </For>
          </ul>
        )}
      </Async>
    </Dialog>
  );
}
