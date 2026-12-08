import { Show } from "solid-js";
import { CardsView } from "./CardsView";
import { UnitsView } from "./UnitsView";
import type { SideModel } from "./view-model";

export type SideTab = "cards" | "units";

export function SideContent(props: { side: SideModel; tab: SideTab }) {
  return (
    <Show when={props.tab === "units"} fallback={<CardsView cards={props.side.cards} />}>
      <UnitsView groups={props.side.groups} />
    </Show>
  );
}
