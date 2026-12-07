import { useNavigate } from "@solidjs/router";
import { createSignal, For, Show } from "solid-js";
import { Async } from "../../data/Async";
import { useJoinTable } from "../../data/mutations";
import { useTables } from "../../data/queries";
import { useSession } from "../../data/session";
import type { Table } from "../../gen/api";
import { paths } from "../../router";
import { Button } from "../../ui/Button";
import { IconButton } from "../../ui/IconButton";
import { Panel } from "../../ui/Panel";
import { EmptyState } from "../../ui/states";
import { TextField } from "../../ui/TextField";
import { matchTables, resourcesLabel, tableOf, timerLabel } from "./table-view";

export function OpenTables() {
  const tables = useTables();
  const session = useSession();
  const join = useJoinTable();
  const navigate = useNavigate();
  const [query, setQuery] = createSignal("");
  const mine = () => tableOf(tables.data ?? [], session.user()?.id ?? 0);
  const enter = async (table: Table) => {
    if (mine()?.id !== table.id) {
      const joined = await join
        .mutate({ id: table.id, body: { invite_code: null } })
        .catch(() => null);
      // The query client toasts the reason.
      if (!joined) return;
    }
    navigate(paths.play.table());
  };
  return (
    <Panel
      label="Open tables"
      head={
        <>
          <h2 class="h2 text-[15px] md:text-lg">
            Open tables <span class="tl text-[13px]">· {tables.data?.length ?? 0}</span>
          </h2>
          <div class="flex gap-2.5 max-md:contents">
            <div class="max-md:order-last max-md:w-full md:w-[300px]">
              <TextField
                type="search"
                label="Search tables"
                hideLabel
                placeholder="Search tables"
                icon="search"
                value={query()}
                onInput={setQuery}
              />
            </div>
            {/* Disabled: search is the only filter so far. */}
            <IconButton icon="filter" label="Filter tables" disabled />
          </div>
        </>
      }
    >
      <div class="flex flex-col gap-2.5 px-3.5 py-4 md:px-[26px] md:pt-[18px] md:pb-[26px]">
        <Async
          query={tables}
          empty={(all) => all.length === 0}
          emptyView={
            <EmptyState
              title="No open tables"
              body="Open one and invite an opponent."
              action={
                <Button small href={paths.play.table()}>
                  Open table
                </Button>
              }
            />
          }
        >
          {(all) => (
            <Show
              when={matchTables(all(), query()).length > 0}
              fallback={<EmptyState title="No table matches" />}
            >
              <div class="cap td flex gap-3.5 px-3.5 max-md:hidden">
                <span class="w-12">Res</span>
                <span class="flex-1">Table</span>
                <span class="w-[150px]">Status</span>
                <span class="w-10">Seats</span>
                <span class="w-[84px]" />
              </div>
              <For each={matchTables(all(), query())}>
                {(table) => (
                  <Row
                    table={table}
                    mine={mine()?.id === table.id}
                    blocked={join.isPending || (mine() !== null && mine()?.id !== table.id)}
                    onEnter={() => enter(table)}
                  />
                )}
              </For>
            </Show>
          )}
        </Async>
      </div>
    </Panel>
  );
}

function Row(props: { table: Table; mine: boolean; blocked: boolean; onEnter: () => void }) {
  const seated = () => props.table.seats.filter(Boolean).length;
  const full = () => seated() === 2;
  const status = () => (full() ? "Full" : "Looking for 1 more");
  const mode = () =>
    `${props.table.settings.ranked ? "Ranked" : "Casual"} · ` +
    timerLabel(props.table.settings.clock_minutes);
  return (
    <div class={["fr row max-md:!items-stretch max-md:py-3", { "is-sel": props.mine }]}>
      <span class="idx w-12">{resourcesLabel(props.table.settings.minerals_limit)}</span>
      <div class="flex min-w-0 flex-1 flex-col leading-tight max-md:gap-[3px] md:py-1.5">
        <span class="rt truncate text-base">{props.table.name}</span>
        <span class={["text-[13px]", props.table.settings.ranked ? "text-chi" : "tl"]}>
          {mode()}
        </span>
        <span class={["text-[13px] md:hidden", full() ? "td" : "st-ok"]}>
          {status()} · {seated()}/2
        </span>
      </div>
      <span class={["w-[150px] text-sm max-md:hidden", full() ? "td" : "st-ok"]}>{status()}</span>
      <span class="num w-10 text-sm max-md:hidden">{seated()}/2</span>
      <Button
        small
        class="w-[84px] self-center"
        disabled={!props.mine && (full() || props.blocked)}
        onClick={props.onEnter}
      >
        {props.mine ? "Open" : "Join"}
      </Button>
    </div>
  );
}
