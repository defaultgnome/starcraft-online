import { describe, expect, it, test, vi } from "vitest";
import { middle_button, pointerInput, watchWheelZoom } from "./canvas-input";

const view = { scale: 0.5, offset_x: 0, offset_y: 0 };
const rect = { left: 10, top: 20 };
const press = { clientX: 60, clientY: 70, button: 0, shiftKey: true, altKey: false };

test("a pointer event is read relative to the canvas", () => {
  expect(pointerInput(view, rect, press, false)).toMatchObject({
    screen_x: 50,
    screen_y: 50,
    button: 0,
    shift: true,
    alt: false,
  });
});

test("with space held only the left button pans, like the middle one", () => {
  expect(pointerInput(view, rect, press, true).button).toBe(middle_button);
  expect(pointerInput(view, rect, { ...press, button: 2 }, true).button).toBe(2);
});

function wheel(locked: boolean, ctrlKey = false) {
  let listener: (event: unknown) => void = () => {};
  const element = {
    addEventListener: (_: string, added: typeof listener) => {
      listener = added;
    },
    removeEventListener: () => {},
    getBoundingClientRect: () => ({ left: 0, top: 0 }),
  } as unknown as HTMLElement;
  const onView = vi.fn();
  const view = () => ({ scale: 0.1, offset_x: 0, offset_y: 0 });
  watchWheelZoom(element, view, onView, () => locked);
  const preventDefault = vi.fn();
  listener({ deltaY: -1, clientX: 10, clientY: 10, ctrlKey, preventDefault });
  return { onView, preventDefault };
}

describe("wheel zoom", () => {
  it("zooms and keeps the page still", () => {
    const { onView, preventDefault } = wheel(false);
    expect(onView).toHaveBeenCalledOnce();
    expect(preventDefault).toHaveBeenCalledOnce();
  });

  it("leaves the wheel to the page when locked", () => {
    const { onView, preventDefault } = wheel(true);
    expect(onView).not.toHaveBeenCalled();
    expect(preventDefault).not.toHaveBeenCalled();
  });

  it("keeps a pinch from zooming the page when locked", () => {
    const { onView, preventDefault } = wheel(true, true);
    expect(onView).not.toHaveBeenCalled();
    expect(preventDefault).toHaveBeenCalledOnce();
  });
});
