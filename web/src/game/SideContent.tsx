import { Show } from "solid-js";
import { CardsView } from "./CardsView";
import { type UnitPicking, UnitsView } from "./UnitsView";
import type { SideModel } from "./view-model";

export type SideTab = "cards" | "units";

export function SideContent(props: UnitPicking & { side: SideModel; tab: SideTab }) {
  return (
    <Show when={props.tab === "units"} fallback={<CardsView cards={props.side.cards} />}>
      <UnitsView groups={props.side.groups} selected={props.selected} onSelect={props.onSelect} />
    </Show>
  );
}
