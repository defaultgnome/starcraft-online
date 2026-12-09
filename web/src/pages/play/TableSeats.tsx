import { Show } from "solid-js";
import { useLeaveTable } from "../../data/mutations";
import type { Me, Table } from "../../gen/api";
import { paths } from "../../router";
import { toast } from "../../ui/toast";
import { OpenSeat, TakenSeat } from "./Seats";
import { inviteLink, listLine, savedSideLine } from "./table-view";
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
  const draft = () => props.state.picked.selected(props.state.options().settings.limits);
  const list = () => (props.table ? props.state.mySeat()?.list : draft());
  const resumed = () => props.table?.resumed ?? null;
  const line = () => {
    const sides = resumed();
    if (sides) return savedSideLine(sides.factions[props.state.hosting() ? 0 : 1]);
    const found = list();
    return found ? listLine(found) : "No list chosen";
  };
  // A resumed table needs no list to be ready.
  const canReady = () => props.state.mySeat()?.list || resumed();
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
      onChangeList={resumed() ? undefined : props.onChangeList}
      onReady={
        canReady()
          ? (ready) => props.state.takeList(props.state.mySeat()?.list?.id ?? null, ready)
          : undefined
      }
    />
  );
}

function TheirSeat(props: Props) {
  const taken = () =>
    props.table?.seats.find((seat) => seat && seat.user.id !== props.me.id) ?? null;
  const line = () => {
    const sides = props.table?.resumed;
    // The other seat of the table: the guest's when this player hosts.
    if (sides) return savedSideLine(sides.factions[props.state.hosting() ? 1 : 0]);
    const list = taken()?.list;
    return list ? listLine(list) : "No list chosen";
  };
  return (
    <Show
      when={taken()}
      fallback={<OpenSeat onInvite={props.table ? () => copyInvite(props.table) : undefined} />}
    >
      {(seat) => (
        <TakenSeat seat={seat()} host={!props.state.hosting()} mine={false} list={line()} />
      )}
    </Show>
  );
}

async function copyInvite(table: Table | null): Promise<void> {
  if (!table) return;
  const link = inviteLink(location.origin, paths.play(), table.id, table.invite_code);
  try {
    await navigator.clipboard.writeText(link);
    toast("Invite link copied");
  } catch {
    toast("Can't copy the invite link", "error");
  }
}
