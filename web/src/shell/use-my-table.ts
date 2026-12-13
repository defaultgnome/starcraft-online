import { useTables } from "../data/queries";
import { useSession } from "../data/session";
import type { Table } from "../gen/api";
import { tableOf } from "../pages/play/table-view";
import { paths } from "../router";

/** The table the user sits at. A read still pending or failed counts as none. */
export function useMyTable(): () => Table | null {
  const session = useSession();
  const tables = useTables(() => session.user() !== null);
  return () => {
    const me = session.user();
    if (!me || tables.isPending || tables.isError) return null;
    return tableOf(tables.data ?? [], me.id);
  };
}

/**
 * Where the Play tab leads: the user's table, if any. The table's "Find a match" tab still
 * reaches `/play` and its open tables.
 */
export function usePlayTabHref(): () => string {
  const table = useMyTable();
  return () => (table() ? paths.play.table() : paths.play());
}
