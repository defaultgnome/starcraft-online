// A player's side of the table: the desktop panel and the body the phone sheet shares.
import { Show } from "solid-js";
import { Avatar } from "../ui/Avatar";
import { Button } from "../ui/Button";
import { Icon } from "../ui/Icon";
import { CardsView } from "./CardsView";
import { UnitsView } from "./UnitsView";
import type { PlayerInfo, SideModel } from "./view-model";

export type SideTab = "cards" | "units";

export function SidePanel(props: {
  player: PlayerInfo;
  side: SideModel;
  tab: SideTab;
  class?: string;
}) {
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
        <SideContent side={props.side} tab={props.tab} />
      </div>
    </aside>
  );
}

export function Supply(props: { side: SideModel }) {
  return (
    <div class="grid grid-cols-2 gap-2">
      <div class="fr px-2.5 py-2">
        <div class="tl text-[11px]">Fielded supply</div>
        <div class="num text-xl">{props.side.fielded_supply ?? "—"}</div>
      </div>
      <div class="fr px-2.5 py-2">
        <div class="tl text-[11px]">Available supply</div>
        <div class="num text-xl">{props.side.available_supply ?? "—"}</div>
      </div>
    </div>
  );
}

export function SideContent(props: { side: SideModel; tab: SideTab }) {
  return (
    <Show when={props.tab === "units"} fallback={<CardsView cards={props.side.cards} />}>
      <UnitsView groups={props.side.groups} />
    </Show>
  );
}

/** Flips a side between its two views; labelled with the one it leads to. */
export function SwapButton(props: { tab: SideTab; player: string; onSwap(next: SideTab): void }) {
  const next = (): SideTab => (props.tab === "cards" ? "units" : "cards");
  return (
    <Button size="small" class="!h-11 min-w-42 gap-2.5" onClick={() => props.onSwap(next())}>
      <Icon name={next() === "units" ? "models" : "cards"} size={18} />
      {next() === "units" ? "Units" : "Cards"}
      <span class="sr-only"> for {props.player}</span>
    </Button>
  );
}
