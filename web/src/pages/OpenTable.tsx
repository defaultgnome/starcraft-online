import { useNavigate } from "@solidjs/router";
import { createSignal, Show, untrack } from "solid-js";
import { Async } from "../data/Async";
import {
  useCreateTable,
  useLeaveTable,
  useSetSeat,
  useStartTable,
  useUpdateTable,
} from "../data/mutations";
import { useTables } from "../data/queries";
import { useSession } from "../data/session";
import type { Me, Table, TableCreate } from "../gen/api";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { Panel } from "../ui/Panel";
import { Toggle } from "../ui/Toggle";
import { toast } from "../ui/toast";
import { ListPicker, resources } from "./play/ListPicker";
import { MatchSettings } from "./play/MatchSettings";
import { PlayTabs } from "./play/PlayTabs";
import { OpenSeat, TakenSeat } from "./play/Seats";
import { useSelectedList } from "./play/selected-list";
import { TableName } from "./play/TableName";
import { default_settings, inviteQuery, startHint, tableOf } from "./play/table-view";

export default function OpenTable() {
  useTitle("Open table");
  const tables = useTables();
  const session = useSession();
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

/** The user's table, or, with `table` null, the draft of one. */
function TablePanel(props: { me: Me; table: Table | null }) {
  const navigate = useNavigate();
  const picked = useSelectedList();
  const create = useCreateTable();
  const update = useUpdateTable();
  const seat = useSetSeat();
  const leave = useLeaveTable();
  const start = useStartTable();
  const [picking, setPicking] = createSignal(false);
  const [draft, setDraft] = createSignal<TableCreate>({
    name: `${untrack(() => props.me.username)
      .split(" ")
      .at(-1)}'s Table`,
    settings: default_settings,
  });

  const hosting = () => !props.table || props.table.host_id === props.me.id;
  const options = (): TableCreate => props.table ?? draft();
  const change = (patch: Partial<TableCreate>) => {
    const next = { name: options().name, settings: options().settings, ...patch };
    if (props.table) update.mutate({ id: props.table.id, body: next });
    else setDraft(next);
  };
  const mySeat = () => props.table?.seats.find((taken) => taken?.user.id === props.me.id);
  const otherSeat = () =>
    props.table?.seats.find((taken) => taken && taken.user.id !== props.me.id) ?? null;
  const takeList = (list_id: number | null, ready: boolean) => {
    if (props.table) seat.mutate({ id: props.table.id, body: { list_id, ready } });
  };
  const open = async () => {
    const list_id = picked.selected()?.id ?? null;
    const table = await create.mutate(draft()).catch(() => null);
    // Failures are toasted by the query client.
    if (table) seat.mutate({ id: table.id, body: { list_id, ready: false } });
  };
  const invite = async () => {
    const table = props.table;
    if (!table) return;
    const query = inviteQuery(table.id, table.invite_code);
    try {
      await navigator.clipboard.writeText(`${location.origin}${paths.play()}${query}`);
      toast("Invite link copied");
    } catch {
      toast("Can't copy the invite link", "error");
    }
  };

  const enterGame = async (id: number) => {
    const started = await start.mutate({ id, body: undefined }).catch(() => null);
    if (started) navigate(paths.game(started.game_id));
  };

  const listLine = () => {
    const list = props.table ? mySeat()?.list : picked.selected();
    return list ? `${list.name} · ${resources(list)}` : "No list chosen";
  };
  const me = () => ({
    user: { ...props.me, deleted: false },
    list: null,
    ready: mySeat()?.ready ?? false,
  });
  const mine = () => (
    <TakenSeat
      seat={me()}
      host={hosting()}
      mine
      list={listLine()}
      onChangeList={() => setPicking(true)}
      onReady={mySeat()?.list ? (ready) => takeList(mySeat()?.list?.id ?? null, ready) : undefined}
    />
  );
  const theirs = () => (
    <Show when={otherSeat()} fallback={<OpenSeat onInvite={props.table ? invite : undefined} />}>
      {(taken) => (
        <TakenSeat
          seat={taken()}
          host={!hosting()}
          mine={false}
          list={taken().list?.name ?? "No list chosen"}
          onChangeList={() => {}}
        />
      )}
    </Show>
  );
  const players = () => (props.table ? props.table.seats.filter(Boolean).length : 1);
  const status = () => {
    if (!props.table) return "Not open yet";
    return props.table.status === "ready" ? "Ready to start" : "Waiting for players";
  };

  return (
    <Panel
      label="Open table"
      head={
        <>
          <PlayTabs />
          <div class="tl flex items-center gap-2.5 text-sm">
            <span class={["dot", props.table?.status === "ready" ? "st-ok" : "st-eq"]} />
            {status()}
          </div>
        </>
      }
    >
      <div class="flex flex-col lg:flex-row">
        <div class="flex min-w-0 flex-col gap-5 px-3.5 py-5 md:px-7 md:pb-[30px] lg:flex-[560_1_0]">
          <div class="flex flex-col gap-4 md:flex-row md:items-start md:justify-between">
            <div class="flex min-w-0 flex-col gap-1.5">
              <TableName
                name={options().name}
                editable={hosting()}
                onRename={(name) => change({ name })}
              />
              <div class="tl">
                Players <span class="num">{players()}</span> of 2
              </div>
            </div>
            <div
              class={[
                "max-md:border-e1 flex flex-col gap-2 max-md:border max-md:px-3.5 max-md:py-3",
                "md:items-end",
              ]}
            >
              <div class="flex items-center justify-between gap-3">
                <span class="cap t1">Private</span>
                <Toggle
                  label="Private table"
                  checked={options().settings.private}
                  disabled={!hosting()}
                  onChange={(value) =>
                    change({ settings: { ...options().settings, private: value } })
                  }
                />
              </div>
              <Show when={options().settings.private}>
                <span class="tl text-[13px]">
                  Invite only
                  <Show when={props.table?.invite_code}>
                    {(code) => (
                      <>
                        {" · code "}
                        <span class="num tracking-widest select-all">{code()}</span>
                      </>
                    )}
                  </Show>
                </span>
              </Show>
            </div>
          </div>
          <div class="rule" />
          <div class="cap td">{hosting() ? "Seat 1 · Host" : "Seat 1"}</div>
          {hosting() ? mine() : theirs()}
          <div class="cap td">Seat 2</div>
          {hosting() ? theirs() : mine()}
          <Show when={props.table}>
            {(table) => (
              <button
                type="button"
                class={[
                  "lk x min-h-11 cursor-pointer self-start border-0 bg-transparent p-0",
                  "text-xs font-bold",
                ]}
                onClick={() => leave.mutate({ id: table().id, body: undefined })}
              >
                {hosting() ? "Close table" : "Leave table"}
              </button>
            )}
          </Show>
        </div>
        <div
          class={[
            "border-e0 flex min-w-0 flex-col gap-4 px-3.5 pt-5 pb-6 md:px-7 md:pb-[34px]",
            "max-lg:border-t lg:flex-[440_1_0] lg:border-l",
          ]}
        >
          <MatchSettings
            settings={options().settings}
            locked={!hosting()}
            onChange={(settings) => change({ settings })}
          />
          <div class="mt-2 flex flex-col items-center gap-3.5">
            <Show
              when={props.table}
              fallback={
                <>
                  <Button
                    variant="cta"
                    class="!h-14 w-full !text-[17px]"
                    disabled={create.isPending}
                    onClick={open}
                  >
                    Open table
                  </Button>
                  <span class="tl text-[13px]">Opening lists your table in the lobby</span>
                </>
              }
            >
              {(table) => (
                <>
                  <Button
                    variant="cta"
                    class="!h-14 w-full !text-[17px]"
                    disabled={!hosting() || table().status !== "ready" || start.isPending}
                    onClick={() => enterGame(table().id)}
                  >
                    Start
                  </Button>
                  <span class="tl text-center text-[13px]">{startHint(table(), hosting())}</span>
                </>
              )}
            </Show>
          </div>
        </div>
      </div>
      <ListPicker
        open={picking()}
        onClose={() => setPicking(false)}
        picked={picked}
        onPick={(list_id) => takeList(list_id, false)}
      />
    </Panel>
  );
}
