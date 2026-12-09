import { createEffect, createSignal, untrack } from "solid-js";
import { useCreateTable, useSetSeat, useUpdateTable } from "../../data/mutations";
import type { Me, Table, TableCreate } from "../../gen/api";
import { useSelectedList } from "./selected-list";
import { default_settings } from "./table-view";
import { applyChange, createTableWriter, type TableChange } from "./table-writer";

/** The state behind the Open table panel. `table` is `null` while it is still a draft. */
export function useOpenTable(me: () => Me, table: () => Table | null) {
  const create = useCreateTable();
  const picked = useSelectedList();
  const options = useTableOptions(me, table);
  const seat = useSetSeat();
  const mySeat = () => table()?.seats.find((taken) => taken?.user.id === me().id) ?? null;
  const takeList = (list_id: number | null, ready: boolean) => {
    const open = table();
    if (open) seat.mutate({ id: open.id, body: { list_id, ready } });
  };

  // Whoever sits down (host, Join, invite link) brings their saved List, once per table.
  let seated_table_id = 0;
  createEffect(
    () => {
      const open = table();
      const list_id = open ? picked.selected(open.settings.limits)?.id : undefined;
      const empty = mySeat() !== null && !mySeat()?.list && !open?.resumed;
      return open && empty && list_id !== undefined ? { id: open.id, list_id } : null;
    },
    (missing) => {
      if (!missing || missing.id === seated_table_id) return;
      seated_table_id = missing.id;
      seat.mutate({ id: missing.id, body: { list_id: missing.list_id, ready: false } });
    },
  );

  return {
    ...options,
    picked,
    mySeat,
    takeList,
    hosting: () => !table() || table()?.host_id === me().id,
    opening: () => create.isPending,
    // The query client toasts a refusal.
    open: () => create.mutate(options.options()).catch(() => null),
  };
}

/** Name and settings: edited locally while a draft, written to the server once open. */
function useTableOptions(me: () => Me, table: () => Table | null) {
  const update = useUpdateTable();
  const [draft, setDraft] = createSignal<TableCreate>({
    name: `${untrack(me).username.split(" ").at(-1)}'s Table`,
    settings: default_settings,
  });
  const [pending, setPending] = createSignal<TableCreate | null>(null);
  const writer = createTableWriter((body) => {
    const id = untrack(table)?.id;
    return id === undefined ? Promise.resolve() : update.mutate({ id, body });
  }, setPending);
  return {
    options: (): TableCreate => pending() ?? table() ?? draft(),
    change: (change: TableChange) => {
      const open = table();
      if (!open) setDraft((last) => applyChange(last, change));
      else writer.change({ name: open.name, settings: open.settings }, change);
    },
  };
}
