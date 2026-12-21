import { useNavigate } from "@solidjs/router";
import { createEffect, createSignal, Show, untrack } from "solid-js";
import { Async } from "../data/Async";
import { started } from "../data/lobby-channel";
import { useTables } from "../data/queries";
import { useSession } from "../data/session";
import type { Me, Table } from "../gen/api";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Panel } from "../ui/Panel";
import { ListPicker } from "./play/ListPicker";
import { MatchSettings } from "./play/MatchSettings";
import { PlayTabs } from "./play/PlayTabs";
import { StartSection } from "./play/StartSection";
import { TableHeader } from "./play/TableHeader";
import { TableSeats } from "./play/TableSeats";
import { settingsLock, tableClosed, tableOf } from "./play/table-view";
import { useOpenTable } from "./play/use-open-table";

export default function OpenTable() {
  useTitle("Open table");
  const tables = useTables();
  const session = useSession();
  useLeaveOnClose(() => {
    const me = session.user();
    return me && tables.data ? (tableOf(tables.data, me.id)?.id ?? null) : undefined;
  });
  return (
    <main class="mx-auto w-full max-w-[1320px] flex-1 p-4 md:p-8">
      <Show when={session.user()}>
        {(me) => (
          <Async query={tables}>
            {(all) => <TablePanel me={me()} table={tableOf(all(), me().id)} />}
          </Async>
        )}
      </Show>
    </main>
  );
}

/** A table that closes (or that the player leaves) sends them to "Find a match". */
function useLeaveOnClose(table_id: () => number | null | undefined): void {
  const navigate = useNavigate();
  createEffect(table_id, (now, before) => {
    if (tableClosed(before, now, untrack(started)?.table_id ?? null)) navigate(paths.play());
  });
}

/** The user's table, or, with `table` null, the draft of one. */
function TablePanel(props: { me: Me; table: Table | null }) {
  const state = useOpenTable(
    () => props.me,
    () => props.table,
  );
  const [picking, setPicking] = createSignal(false);
  const lock = () => settingsLock(props.table, state.hosting());
  return (
    <Panel label="Open table" head={<PanelHead table={props.table} />}>
      <div class="flex flex-col lg:flex-row">
        <div class="flex min-w-0 flex-col gap-5 px-3.5 py-5 md:px-7 md:pb-[30px] lg:flex-[560_1_0]">
          <TableHeader
            table={props.table}
            options={state.options()}
            hosting={state.hosting()}
            onChange={state.change}
          />
          <div class="rule" />
          <TableSeats
            me={props.me}
            table={props.table}
            state={state}
            onChangeList={() => setPicking(true)}
          />
        </div>
        <div
          class={[
            "border-e0 flex min-w-0 flex-col gap-4 px-3.5 pt-5 pb-6 md:px-7 md:pb-[34px]",
            "max-lg:border-t lg:flex-[440_1_0] lg:border-l",
          ]}
        >
          <Show when={lock().note}>
            {(note) => (
              <p role="status" class="t0 m-0 text-[13px] font-semibold">
                {note()}
              </p>
            )}
          </Show>
          <MatchSettings
            settings={state.options().settings}
            locked={lock().locked}
            guestSeated={props.table?.seats.some((seat) => seat?.user.guest) ?? false}
            onChange={(settings) => state.change({ settings })}
          />
          <StartSection
            table={props.table}
            hosting={state.hosting()}
            opening={state.opening()}
            onOpen={state.open}
          />
        </div>
      </div>
      <ListPicker
        open={picking()}
        onClose={() => setPicking(false)}
        picked={state.picked}
        table={state.options().settings}
        onPick={(list_id) => state.takeList(list_id, false)}
      />
    </Panel>
  );
}

function PanelHead(props: { table: Table | null }) {
  const status = () => {
    if (!props.table) return "Not open yet";
    return props.table.status === "ready" ? "Ready to start" : "Waiting for players";
  };
  return (
    <>
      <PlayTabs />
      <div class="tl flex items-center gap-2.5 text-sm">
        <span class={["dot", props.table?.status === "ready" ? "st-ok" : "st-eq"]} />
        {status()}
      </div>
    </>
  );
}
