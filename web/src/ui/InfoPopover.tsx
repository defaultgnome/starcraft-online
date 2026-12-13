// ⓘ popovers: a native popover (light dismiss and Escape for free) next to what it explains.
import type { JSX } from "@solidjs/web";
import { createSignal, createUniqueId } from "solid-js";
import { Icon } from "./Icon";

const panel_class = [
  "pmenu before:!hidden !fixed right-auto bottom-auto m-0",
  "whitespace-normal max-w-[92vw]",
].join(" ");
const gap = 6;
const margin = 8;

/** Puts a shown popover under `anchor` (above when short of room), kept inside the window. */
export function placeBeside(popover: HTMLElement, anchor: Element) {
  const near = anchor.getBoundingClientRect();
  const { width, height } = popover.getBoundingClientRect();
  const below = near.bottom + gap;
  const above = near.top - gap - height;
  let left = Math.min(near.left, window.innerWidth - width - margin);
  let top = below;
  if (below + height > window.innerHeight - margin) {
    // Too tall to sit above or below: go beside the anchor, so the anchor stays clickable.
    if (above >= margin) top = above;
    else {
      top = margin;
      left = near.right + gap;
      if (left + width > window.innerWidth - margin) left = near.left - gap - width;
    }
  }
  popover.style.left = `${Math.max(margin, left)}px`;
  popover.style.top = `${Math.max(margin, top)}px`;
}

/**
 * As the popover opens: place it, and focus it so Esc and reading work from the keys. As it
 * closes: give focus back to the anchor, unless it went somewhere real (a click elsewhere).
 */
export function onInfoToggle(event: ToggleEvent, anchor: () => Element | undefined) {
  const popover = event.currentTarget as HTMLElement;
  const from = anchor();
  if (event.newState === "open") {
    if (from) placeBeside(popover, from);
    popover.focus({ preventScroll: true });
    return;
  }
  const active = document.activeElement;
  if (active === document.body || popover.contains(active)) (from as HTMLElement)?.focus();
}

/** An ⓘ button, or one worded `text`, and the popover it opens with `children` in it. */
export function InfoPopover(props: {
  label: string;
  text?: string;
  children: JSX.Element;
  class?: string;
}) {
  const id = `info-${createUniqueId()}`;
  let button: HTMLButtonElement | undefined;
  const [open, setOpen] = createSignal(false);
  return (
    <>
      <button
        ref={(element) => {
          button = element;
        }}
        type="button"
        popovertarget={id}
        aria-label={props.label}
        aria-haspopup="dialog"
        aria-expanded={open() ? "true" : "false"}
        title={props.label}
        class={[
          "fr ib relative z-10 flex-none",
          props.text ? "!w-auto gap-1.5 px-3 text-sm max-md:!h-11" : "max-md:!size-11",
          props.class,
        ]}
      >
        <Icon name="info" size={14} />
        {props.text}
      </button>
      <div
        id={id}
        popover="auto"
        role="dialog"
        aria-label={props.label}
        tabindex="-1"
        class={[panel_class, "w-96 p-3 text-sm"]}
        onToggle={(event) => {
          setOpen(event.newState === "open");
          onInfoToggle(event, () => button);
        }}
      >
        {props.children}
      </div>
    </>
  );
}

export const info_panel_class = panel_class;
