// ⓘ popovers: a native popover (light dismiss and Escape for free) next to what it explains.
import type { JSX } from "@solidjs/web";
import { createUniqueId } from "solid-js";
import { Icon } from "./Icon";

const panel_class = [
  "pmenu before:!hidden !fixed right-auto bottom-auto m-0",
  "whitespace-normal max-w-[min(40rem,92vw)]",
].join(" ");
const gap = 6;
const margin = 8;

/** Puts a shown popover under `anchor` (above when short of room), kept inside the window. */
export function placeBeside(popover: HTMLElement, anchor: Element) {
  const near = anchor.getBoundingClientRect();
  const { width, height } = popover.getBoundingClientRect();
  const left = Math.min(near.left, window.innerWidth - width - margin);
  const below = near.bottom + gap;
  const top = below + height > window.innerHeight ? near.top - gap - height : below;
  popover.style.left = `${Math.max(margin, left)}px`;
  popover.style.top = `${Math.max(margin, top)}px`;
}

/** Called as the popover opens: place it, and focus it so Esc and reading work from the keys. */
export function onInfoToggle(event: ToggleEvent, anchor: () => Element | undefined) {
  if (event.newState !== "open") return;
  const popover = event.currentTarget as HTMLElement;
  const from = anchor();
  if (from) placeBeside(popover, from);
  popover.focus({ preventScroll: true });
}

/** An ⓘ button and the popover it opens. The popover's content is `children`. */
export function InfoPopover(props: { label: string; children: JSX.Element; class?: string }) {
  const id = `info-${createUniqueId()}`;
  let button: HTMLButtonElement | undefined;
  return (
    <>
      <button
        ref={(element) => {
          button = element;
        }}
        type="button"
        popovertarget={id}
        aria-label={props.label}
        title={props.label}
        class={["fr ib relative z-10 flex-none max-md:!size-11", props.class]}
      >
        <Icon name="info" size={14} />
      </button>
      <div
        id={id}
        popover="auto"
        role="dialog"
        aria-label={props.label}
        tabindex="-1"
        class={[panel_class, "w-96 p-3 text-sm"]}
        onToggle={(event) => onInfoToggle(event, () => button)}
      >
        {props.children}
      </div>
    </>
  );
}

export const info_panel_class = panel_class;
