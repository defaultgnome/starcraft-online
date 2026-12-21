// The canvas's own DOM input: wheel zoom, the held space bar, and a pointer event's coordinates.
import { type PointerInput, spaceStartsPan } from "./interaction";
import { toWorld, type Viewport, zoomAt } from "./viewport";

export const middle_button = 1;

const zoom_step = 1.15;

export function pointerInput(
  view: Viewport,
  rect: { left: number; top: number },
  event: Pick<PointerEvent, "clientX" | "clientY" | "button" | "shiftKey" | "altKey">,
  space_held: boolean,
): PointerInput {
  const screen_x = event.clientX - rect.left;
  const screen_y = event.clientY - rect.top;
  return {
    world: toWorld(view, screen_x, screen_y),
    screen_x,
    screen_y,
    // Space plus drag pans, like the middle button.
    button: space_held && event.button === 0 ? middle_button : event.button,
    shift: event.shiftKey,
    alt: event.altKey,
  };
}

/** Zooms about the pointer until the returned function is called; locked, the wheel scrolls. */
export function watchWheelZoom(
  element: HTMLElement,
  view: () => Viewport,
  onView: (view: Viewport) => void,
  locked: () => boolean,
): () => void {
  const onWheel = (event: WheelEvent) => {
    // Ctrl+wheel (and a trackpad pinch) zooms the whole page: held back even when locked.
    if (locked() && !event.ctrlKey) return;
    event.preventDefault();
    if (locked()) return;
    const rect = element.getBoundingClientRect();
    const factor = event.deltaY < 0 ? zoom_step : 1 / zoom_step;
    onView(zoomAt(view(), event.clientX - rect.left, event.clientY - rect.top, factor));
  };
  // Non-passive, or the page would scroll while the wheel zooms.
  element.addEventListener("wheel", onWheel, { passive: false });
  return () => element.removeEventListener("wheel", onWheel);
}

/** Tracks the space bar while it means "pan", until the returned function is called. */
export function watchSpaceHeld(
  element: Element,
  held: () => boolean,
  setHeld: (held: boolean) => void,
): () => void {
  const onKeyDown = (event: KeyboardEvent) => {
    if (event.code !== "Space") return;
    const takes = spaceStartsPan({
      held: held(),
      canvas_focused: document.activeElement === element,
      canvas_hovered: element.matches(":hover"),
      nothing_focused: document.activeElement === document.body,
    });
    if (takes) {
      setHeld(true);
      event.preventDefault();
    }
  };
  const onKeyUp = (event: KeyboardEvent) => {
    if (event.code === "Space") setHeld(false);
  };
  // A key released while the window had no focus never reaches keyup.
  const onBlur = () => setHeld(false);
  window.addEventListener("keydown", onKeyDown);
  window.addEventListener("keyup", onKeyUp);
  window.addEventListener("blur", onBlur);
  return () => {
    window.removeEventListener("keydown", onKeyDown);
    window.removeEventListener("keyup", onKeyUp);
    window.removeEventListener("blur", onBlur);
  };
}
