// The one Unit info popover of the game screen, opened from a row's ⓘ or from elsewhere.
import { createSignal, Show } from "solid-js";
import { UnitSheet } from "../pages/lists/UnitSheet";
import { info_panel_class, onInfoToggle } from "../ui/InfoPopover";
import type { UnitModel } from "./view-model";

const [shown, setShown] = createSignal<UnitModel | null>(null);
let host: HTMLDivElement | undefined;
let anchor: Element | undefined;

/** Opens a Unit's info (stats, upgrades, damage) beside `from`; needs a `UnitInfoHost` mounted. */
export function openUnitInfo(unit: UnitModel, from: Element) {
  if (!host) return;
  anchor = from;
  setShown(unit);
  if (host.matches(":popover-open")) host.hidePopover();
  host.showPopover();
}

export function UnitInfoHost() {
  return (
    <div
      ref={(element) => {
        host = element;
      }}
      popover="auto"
      role="dialog"
      aria-label="Unit info"
      tabindex="-1"
      class={[info_panel_class, "max-h-[75dvh] w-[40rem] overflow-y-auto p-4"]}
      onToggle={(event) => onInfoToggle(event, () => anchor)}
    >
      <Show when={shown()}>{(unit) => <UnitInfo unit={unit()} />}</Show>
    </div>
  );
}

function UnitInfo(props: { unit: UnitModel }) {
  return (
    <div class="flex flex-col gap-3">
      <h2 class="h2 text-base">{props.unit.name}</h2>
      <p class="t1 text-sm">
        Models {props.unit.models_alive}/{props.unit.models_max} · Damage {props.unit.damage}
        {props.unit.upgrades.length > 0 ? ` · Upgrades: ${props.unit.upgrades.join(", ")}` : ""}
      </p>
      <UnitSheet profile={props.unit.profile} />
    </div>
  );
}
