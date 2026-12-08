import { onCleanup } from "solid-js";

export const long_press_ms = 500;
/** A finger that moves further than this is scrolling. */
const move_pixels_max = 10;

/**
 * Handlers to spread on an element: right click, or a held finger, calls `open`. The action
 * must also have a button of its own (ADR-0025).
 */
export function longPress(open: () => void) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let from = { x: 0, y: 0 };
  // Android also sends `contextmenu` for the same hold: it must not open twice.
  let fired = false;
  const drop = () => clearTimeout(timer);
  // The element can go while a finger is still down on it.
  onCleanup(drop);
  return {
    onPointerDown: (event: PointerEvent) => {
      drop();
      fired = false;
      if (event.pointerType === "mouse" || onControl(event.target)) return;
      from = { x: event.clientX, y: event.clientY };
      timer = setTimeout(() => {
        fired = true;
        open();
      }, long_press_ms);
    },
    onPointerMove: (event: PointerEvent) => {
      const moved = Math.hypot(event.clientX - from.x, event.clientY - from.y);
      if (moved > move_pixels_max) drop();
    },
    onPointerUp: drop,
    onPointerCancel: drop,
    onContextMenu: (event: MouseEvent) => {
      if (onControl(event.target)) return;
      event.preventDefault();
      drop();
      if (!fired) open();
      fired = false;
    },
  };
}

/** A hold or right click on a control is that control's: lifting a finger would click it. */
function onControl(target: EventTarget | null): boolean {
  const selector = "button, a, input, summary";
  return typeof Element !== "undefined" && target instanceof Element && !!target.closest(selector);
}
