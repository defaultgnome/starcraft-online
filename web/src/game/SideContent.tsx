import { Show } from "solid-js";
import { type CardPaying, CardsView } from "./CardsView";
import { type UnitPicking, UnitsView } from "./UnitsView";
import type { SideModel } from "./view-model";

export type SideTab = "cards" | "units";

const tab_names: [SideTab, string][] = [
  ["units", "Units"],
  ["cards", "Cards"],
];

type SideContentProps = UnitPicking & {
  side: SideModel;
  tab: SideTab;
  pay?: CardPaying;
  /** The cards (by index) that can be clicked to use, and the click. */
  usableCards?: number[];
  onCard?: (index: number) => void;
};

export function SideContent(props: SideContentProps) {
  return (
    <Show
      when={props.tab === "units"}
      fallback={
        <CardsView
          cards={props.side.cards}
          pay={props.pay}
          usable={props.usableCards}
          onUse={props.onCard}
        />
      }
    >
      <UnitsView
        groups={props.side.groups}
        hidden={props.side.reserves_hidden}
        selected={props.selected}
        onSelect={props.onSelect}
        hovered={props.hovered}
        onHover={props.onHover}
      />
    </Show>
  );
}

/** Units | Cards, at the top of a side. */
export function SideTabs(props: { tab: SideTab; onTab(tab: SideTab): void }) {
  return (
    <div class="seg" role="tablist" aria-label="Show">
      {tab_names.map(([tab, name]) => (
        <button
          type="button"
          role="tab"
          aria-selected={props.tab === tab ? "true" : "false"}
          class={["!h-9 !w-auto flex-1 text-xs font-semibold", { on: props.tab === tab }]}
          onClick={() => props.onTab(tab)}
        >
          {name}
        </button>
      ))}
    </div>
  );
}
