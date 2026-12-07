import type { TableCreate, TableSettings } from "../../gen/api";

export interface TableChange {
  name?: string;
  settings?: Partial<TableSettings>;
}

export function applyChange(base: TableCreate, change: TableChange): TableCreate {
  return {
    name: change.name ?? base.name,
    settings: { ...base.settings, ...change.settings },
  };
}

/**
 * The server takes the whole name and settings, so each edit goes over the newest unsaved one,
 * and writes go one at a time. `show` gets the unsaved value, `null` once the server has it.
 */
export function createTableWriter(
  send: (body: TableCreate) => Promise<unknown>,
  show: (pending: TableCreate | null) => void,
) {
  let latest: TableCreate | null = null;
  let queue: Promise<unknown> = Promise.resolve();
  return {
    change(saved: TableCreate, change: TableChange): Promise<unknown> {
      const next = applyChange(latest ?? saved, change);
      latest = next;
      show(next);
      queue = queue
        .then(() => send(next))
        // The query client toasts the reason.
        .catch(() => {})
        .then(() => {
          if (latest !== next) return;
          latest = null;
          show(null);
        });
      return queue;
    },
  };
}
