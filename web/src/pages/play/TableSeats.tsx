import { Show } from "solid-js";
import { useLeaveTable } from "../../data/mutations";
import type { Me, Table } from "../../gen/api";
import { paths } from "../../router";
import { toast } from "../../ui/toast";
import { formatMinerals } from "../../ui/values";
import { OpenSeat, TakenSeat } from "./Seats";
import { inviteQuery } from "./table-view";
import type { useOpenTable } from "./use-open-table";

interface Props {
  me: Me;
  table: Table | null;
  state: ReturnType<typeof useOpenTable>;
  onChangeList: () => void;
}

export function TableSeats(props: Props) {
  const leave = useLeaveTable();
  const hosting = () => props.state.hosting();
  return (
    <>
      <div class="cap td">{hosting() ? "Seat 1 · Host" : "Seat 1"}</div>
      {hosting() ? <MySeat {...props} /> : <TheirSeat {...props} />}
      <div class="cap td">Seat 2</div>
      {hosting() ? <TheirSeat {...props} /> : <MySeat {...props} />}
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
    </>
  );
}

function MySeat(props: Props) {
  const list = () => (props.table ? props.state.mySeat()?.list : props.state.picked.selected());
  const line = () => {
    const found = list();
    return found ? `${found.name} · ${formatMinerals(found.minerals)}` : "No list chosen";
  };
  const seat = () => ({
    user: { ...props.me, deleted: false },
    list: null,
    ready: props.state.mySeat()?.ready ?? false,
  });
  return (
    <TakenSeat
      seat={seat()}
      host={props.state.hosting()}
      mine
      list={line()}
      onChangeList={props.onChangeList}
      onReady={
        props.state.mySeat()?.list
          ? (ready) => props.state.takeList(props.state.mySeat()?.list?.id ?? null, ready)
          : undefined
      }
    />
  );
}

function TheirSeat(props: Props) {
  const taken = () =>
    props.table?.seats.find((seat) => seat && seat.user.id !== props.me.id) ?? null;
  return (
    <Show
      when={taken()}
      fallback={<OpenSeat onInvite={props.table ? () => copyInvite(props.table) : undefined} />}
    >
      {(seat) => (
        <TakenSeat
          seat={seat()}
          host={!props.state.hosting()}
          mine={false}
          list={seat().list?.name ?? "No list chosen"}
          onChangeList={() => {}}
        />
      )}
    </Show>
  );
}

async function copyInvite(table: Table | null): Promise<void> {
  if (!table) return;
  const query = inviteQuery(table.id, table.invite_code);
  try {
    await navigator.clipboard.writeText(`${location.origin}${paths.play()}${query}`);
    toast("Invite link copied");
  } catch {
    toast("Can't copy the invite link", "error");
  }
}
