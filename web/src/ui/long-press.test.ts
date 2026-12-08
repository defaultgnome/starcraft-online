import { createRoot } from "solid-js";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { long_press_ms, longPress } from "./long-press";

const touch = (x = 0, y = 0) =>
  ({ pointerType: "touch", clientX: x, clientY: y, target: null }) as unknown as PointerEvent;
const menu = () => ({ preventDefault: vi.fn() }) as unknown as MouseEvent;

describe("a long press", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("opens after the hold, once even when the browser also asks for a menu", () => {
    const open = vi.fn();
    const press = longPress(open);
    press.onPointerDown(touch());
    vi.advanceTimersByTime(long_press_ms - 1);
    expect(open).not.toHaveBeenCalled();
    vi.advanceTimersByTime(1);
    const event = menu();
    press.onContextMenu(event);
    expect(open).toHaveBeenCalledTimes(1);
    expect(event.preventDefault).toHaveBeenCalled();
  });

  it("is dropped by lifting, scrolling away, or the menu arriving first", () => {
    const open = vi.fn();
    const press = longPress(open);
    press.onPointerDown(touch());
    press.onPointerUp();
    press.onPointerDown(touch());
    press.onPointerMove(touch(0, 20));
    vi.advanceTimersByTime(long_press_ms);
    expect(open).not.toHaveBeenCalled();
    press.onPointerDown(touch());
    press.onContextMenu(menu());
    vi.advanceTimersByTime(long_press_ms);
    expect(open).toHaveBeenCalledTimes(1);
  });

  it("opens on a right click, and a held mouse button does nothing", () => {
    const open = vi.fn();
    const press = longPress(open);
    press.onPointerDown({ pointerType: "mouse" } as PointerEvent);
    vi.advanceTimersByTime(long_press_ms);
    expect(open).not.toHaveBeenCalled();
    press.onContextMenu(menu());
    expect(open).toHaveBeenCalledTimes(1);
  });
});

describe("a long press and its surroundings", () => {
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it("leaves a right click on a control to that control", () => {
    class Control {
      closest() {
        return this;
      }
    }
    vi.stubGlobal("Element", Control);
    const open = vi.fn();
    const event = { target: new Control(), preventDefault: vi.fn() };
    longPress(open).onContextMenu(event as unknown as MouseEvent);
    expect(open).not.toHaveBeenCalled();
    expect(event.preventDefault).not.toHaveBeenCalled();
  });

  it("is dropped when its element goes", () => {
    vi.useFakeTimers();
    const open = vi.fn();
    createRoot((dispose) => {
      longPress(open).onPointerDown(touch());
      dispose();
    });
    vi.advanceTimersByTime(long_press_ms);
    expect(open).not.toHaveBeenCalled();
  });
});
