// The one Unit info popover of the game screen, opened from a row's ⓘ or from elsewhere.
import { createSignal, onCleanup, Show } from "solid-js";
import { UnitSheet } from "../pages/lists/UnitSheet";
import { info_panel_class, onInfoToggle } from "../ui/InfoPopover";
import type { UnitModel } from "./view-model";

const [shown, setShown] = createSignal<UnitModel | null>(null);
const [open_anchor, setOpenAnchor] = createSignal<Element | null>(null);
let host: HTMLDivElement | undefined;
let anchor: Element | undefined;
// Light dismiss closes the popover on pointerdown, before the click that would toggle it.
let closed: { anchor: Element | undefined; at: number } | null = null;
const click_after_dismiss_ms = 400;

/** Opens a Unit's info (stats, upgrades, damage) beside `from`; needs a `UnitInfoHost` mounted. */
export function openUnitInfo(unit: UnitModel, from: Element) {
  if (!host?.isConnected) return;
  const open = host.matches(":popover-open");
  if (open && anchor === from) return host.hidePopover();
  if (closed?.anchor === from && performance.now() - closed.at < click_after_dismiss_ms) return;
  anchor = from;
  setShown(unit);
  if (open) host.hidePopover();
  host.showPopover();
}

/** For the ⓘ's `aria-expanded`: is the Unit info open beside this button? */
export const unitInfoOpenFor = (from: Element | undefined) =>
  from !== undefined && open_anchor() === from;

export function UnitInfoHost() {
  let element: HTMLDivElement | undefined;
  onCleanup(() => {
    // Only a host that has left the page; a re-run of the owner must not drop a live one.
    if (host !== element || element?.isConnected) return;
    host = undefined;
    anchor = undefined;
  });
  return (
    <div
      ref={(each) => {
        element = each;
        host = each;
        // `beforetoggle` is synchronous, so it is noted before the click that follows the dismiss.
        each.addEventListener("beforetoggle", (event) => {
          if ((event as ToggleEvent).newState === "closed") {
            closed = { anchor, at: performance.now() };
          }
        });
      }}
      popover="auto"
      role="dialog"
      aria-label="Unit info"
      tabindex="-1"
      class={[info_panel_class, "max-h-[75dvh] w-[min(56rem,92vw)] overflow-y-auto p-4"]}
      onToggle={(event) => {
        const opened = event.newState === "open";
        setOpenAnchor(opened ? (anchor ?? null) : null);
        onInfoToggle(event, () => anchor);
      }}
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
      </p>
      <UnitSheet
        profile={props.unit.profile}
        taken={props.unit.upgrades}
        models={props.unit.models_alive}
        in_game
      />
    </div>
  );
}
