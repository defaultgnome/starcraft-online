import { expect, test } from "vitest";
import { middle_button, pointerInput } from "./canvas-input";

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
