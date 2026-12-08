// A player's side of the table: the desktop panel and the body the phone sheet shares.
import { Show } from "solid-js";
import { Avatar } from "../ui/Avatar";
import { SideContent, type SideTab } from "./SideContent";
import { Supply } from "./Supply";
import type { UnitPicking } from "./UnitsView";
import type { PlayerInfo, SideModel } from "./view-model";

export function SidePanel(
  props: UnitPicking & {
    player: PlayerInfo;
    side: SideModel;
    tab: SideTab;
    class?: string;
  },
) {
  return (
    <aside class={["panel min-h-0 flex-col", props.class]} aria-label={props.player.name}>
      <div class="head !flex-col !items-stretch !gap-3 !px-4 !pt-4 !pb-3.5">
        <div class="flex items-center gap-3">
          <Avatar name={props.player.name} />
          <div class="flex min-w-0 flex-1 flex-col leading-tight">
            <h2 class="h2 text-[15px]">{props.player.list}</h2>
            <span class="tl text-[13px]">{props.player.name}</span>
          </div>
          <Show when={props.side.active}>
            <span class="pill t0">Active</span>
          </Show>
        </div>
        <Supply side={props.side} />
      </div>
      <div class="flex min-h-0 flex-1 flex-col gap-2 overflow-y-auto px-3 py-3.5">
        <SideContent
          side={props.side}
          tab={props.tab}
          selected={props.selected}
          onSelect={props.onSelect}
        />
      </div>
    </aside>
  );
}
