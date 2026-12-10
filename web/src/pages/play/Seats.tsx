import { Show } from "solid-js";
import type { Seat } from "../../gen/api";
import { Avatar } from "../../ui/Avatar";
import { Button } from "../../ui/Button";
import { Icon } from "../../ui/Icon";

const row = "fr row !gap-3 !px-3 py-3 md:!gap-4 md:!px-4 md:min-h-[84px]";

export function TakenSeat(props: {
  seat: Seat;
  host: boolean;
  mine: boolean;
  /** The List line, e.g. "Iron Vanguard · 1,000 minerals". */
  list: string;
  /** Absent where the list is not the player's to choose. */
  onChangeList?: () => void;
  /** Absent before the table is open, and on the other player's seat. */
  onReady?: (ready: boolean) => void;
}) {
  return (
    <div class={[row, "flex-wrap", { "is-sel": props.mine }]}>
      <Avatar name={props.seat.user.username} />
      <div class="flex min-w-0 flex-1 flex-col gap-[3px] leading-tight">
        <div class="flex flex-wrap items-center gap-x-2.5 gap-y-1">
          <span class="rt x text-[15px]">{props.seat.user.username}</span>
          <Show when={props.host}>
            <span class="pill text-chi">Host</span>
          </Show>
          <Show when={props.seat.ready}>
            <span class="pill st-ok">Ready</span>
          </Show>
        </div>
        <span class="tl text-sm">{props.list}</span>
      </div>
      <Show when={props.mine}>
        <div class="flex gap-2.5 max-md:w-full max-md:[&>*]:flex-1">
          <Show when={props.onChangeList}>
            <Button size="small" onClick={() => props.onChangeList?.()}>
              Change list
            </Button>
          </Show>
          <Show when={props.onReady}>
            <Button
              size="small"
              color={props.seat.ready ? "primary" : "secondary"}
              onClick={() => props.onReady?.(!props.seat.ready)}
            >
              {props.seat.ready ? "Not ready" : "Ready"}
            </Button>
          </Show>
        </div>
      </Show>
    </div>
  );
}

export function OpenSeat(props: { onInvite?: () => void }) {
  return (
    <div class={[row, "seat-empty flex-wrap"]}>
      <span class="hex bg-e0 flex h-[50px] w-11 items-center justify-center">
        <span class="hex bg-bg0 text-td flex h-[46px] w-10 items-center justify-center">
          <Icon name="plus" size={18} />
        </span>
      </span>
      <div class="flex min-w-0 flex-1 flex-col gap-[3px] leading-tight">
        <span class="x text-t2 text-[15px] font-semibold">Open seat</span>
        <span class="text-t2 text-sm">Waiting for an opponent…</span>
      </div>
      <div class="flex gap-2.5 max-md:w-full max-md:[&>*]:flex-1">
        <Button size="small" disabled={!props.onInvite} onClick={props.onInvite}>
          Invite friend
        </Button>
        <Button size="small" title="Coming later" disabled>
          Add a bot
        </Button>
      </div>
    </div>
  );
}
