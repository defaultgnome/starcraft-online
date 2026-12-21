// A player's side of the table: the desktop panel.
import { Show } from "solid-js";
import { Avatar } from "../ui/Avatar";
import type { PlayerColour } from "../gen/engine";
import { IconButton } from "../ui/IconButton";
import type { CardPaying } from "./CardsView";
import { SideContent, type SideTab, SideTabs } from "./SideContent";
import { Supply } from "./Supply";
import type { UnitPicking } from "./UnitsView";
import type { PlayerInfo, SideModel } from "./view-model";

export function SidePanel(
  props: UnitPicking & {
    player: PlayerInfo;
    side: SideModel;
    tab: SideTab;
    usableCards?: number[];
    onCard?: (index: number) => void;
    onTab(tab: SideTab): void;
    /** Your own side, while an ability is being paid. */
    pay?: CardPaying;
    /** Which side of the board: it folds towards it. */
    at: "left" | "right";
    /** The Colour the player's Units are drawn in, shown as the outline. */
    colour: PlayerColour;
    collapsed: boolean;
    onCollapse(collapsed: boolean): void;
    class?: string;
  },
) {
  const folds_left = () => props.at === "left";
  return (
    <aside
      class={[
        "panel min-h-0 flex-none flex-col",
        `edge-${props.colour}`,
        props.collapsed ? "w-11" : "w-64",
        props.class,
      ]}
      aria-label={props.player.name}
    >
      <Show
        when={!props.collapsed}
        fallback={
          <div class="flex flex-col items-center gap-3 py-2">
            <IconButton
              icon={folds_left() ? "chevron-right" : "chevron-left"}
              label={`Show ${props.player.name}'s side`}
              onClick={() => props.onCollapse(false)}
            />
            <Avatar name={props.player.name} size="small" />
            <Show when={props.side.active}>
              <span class="bg-ehi size-2 rounded-full" role="img" aria-label="Active" />
            </Show>
          </div>
        }
      >
        <div class="head !flex-col !flex-nowrap !items-stretch !gap-2.5 !px-3 !pt-3 !pb-3">
          <div class="flex items-center gap-2.5">
            <Avatar name={props.player.name} size="small" />
            <div class="flex min-w-0 flex-1 flex-col leading-tight">
              <h2 class="h2 truncate text-sm">{props.player.list}</h2>
              <span class="tl truncate text-xs">{props.player.name}</span>
            </div>
            <Show when={props.side.active}>
              <span class="bg-ehi size-2 flex-none rounded-full" role="img" aria-label="Active" />
            </Show>
            <IconButton
              icon={folds_left() ? "chevron-left" : "chevron-right"}
              label={`Hide ${props.player.name}'s side`}
              onClick={() => props.onCollapse(true)}
            />
          </div>
          <SideTabs tab={props.tab} onTab={props.onTab} />
        </div>
        <div class="flex min-h-0 flex-1 flex-col gap-2 overflow-y-auto px-3 py-3">
          <Supply side={props.side} />
          <SideContent
            side={props.side}
            tab={props.tab}
            pay={props.pay}
            usableCards={props.usableCards}
            onCard={props.onCard}
            selected={props.selected}
            onSelect={props.onSelect}
            hovered={props.hovered}
            onHover={props.onHover}
          />
        </div>
      </Show>
    </aside>
  );
}
