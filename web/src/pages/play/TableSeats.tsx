import { createSignal, Show } from "solid-js";
import { useLeaveTable } from "../../data/mutations";
import type { Me, Table } from "../../gen/api";
import { Button } from "../../ui/Button";
import { Dialog } from "../../ui/Dialog";
import { OpenSeat, TakenSeat } from "./Seats";
import { copyInvite } from "./invite";
import { listLine, savedSideLine } from "./table-view";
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
  const [confirming, setConfirming] = createSignal(false);
  const opponentSeated = (table: Table) =>
    table.seats.some((seat) => seat && seat.user.id !== props.me.id);
  const close = (id: number) => {
    setConfirming(false);
    leave.mutate({ id, body: undefined });
  };
  return (
    <>
      <div class="cap td">{hosting() ? "Seat 1 · Host" : "Seat 1"}</div>
      {hosting() ? <MySeat {...props} /> : <TheirSeat {...props} />}
      <div class="cap td">Seat 2</div>
      {hosting() ? <TheirSeat {...props} /> : <MySeat {...props} />}
      <Show when={props.table}>
        {(table) => (
          <>
            <button
              type="button"
              class={[
                "lk x min-h-11 self-start border-0 bg-transparent p-0 text-xs font-bold",
                "disabled:opacity-50",
              ]}
              disabled={leave.isPending}
              onClick={() =>
                hosting() && opponentSeated(table()) ? setConfirming(true) : close(table().id)
              }
            >
              {leave.isPending
                ? hosting()
                  ? "Closing…"
                  : "Leaving…"
                : hosting()
                  ? "Close table"
                  : "Leave table"}
            </button>
            <Dialog open={confirming()} onClose={() => setConfirming(false)} title="Close table">
              <p class="t1 mb-6">Close the table? Your opponent will be removed.</p>
              <div class="flex justify-end gap-3">
                <Button size="small" autofocus onClick={() => setConfirming(false)}>
                  Cancel
                </Button>
                <Button color="danger" size="small" onClick={() => close(table().id)}>
                  Close table
                </Button>
              </div>
            </Dialog>
          </>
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
