import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { createBoardKeys } from "./board-keys";

class FakeElement {
  on_board: boolean;
  tag: string;
  constructor(on_board: boolean, tag = "div") {
    this.on_board = on_board;
    this.tag = tag;
  }
  closest(selector: string) {
    if (selector === "[data-board]") return this.on_board ? this : null;
    return selector.split(", ").includes(this.tag) ? this : null;
  }
}

let events: EventTarget;
beforeEach(() => {
  events = new EventTarget();
  vi.stubGlobal("window", events);
  vi.stubGlobal("Element", FakeElement);
  vi.stubGlobal("document", { body: new FakeElement(false) });
});
afterEach(() => vi.unstubAllGlobals());

function setup() {
  const spaceTap = vi.fn();
  const keys = createBoardKeys({ abort: vi.fn(), fit: vi.fn(), spaceTap });
  keys.listen();
  const key = (type: "keydown" | "keyup", on_board = true) => {
    const event = new Event(type);
    const target = new FakeElement(on_board);
    Object.defineProperties(event, { code: { value: "Space" }, target: { value: target } });
    events.dispatchEvent(event);
  };
  return { keys, key, spaceTap };
}

test("Space pressed and released on the board is a tap", () => {
  const { key, spaceTap } = setup();
  key("keydown");
  key("keyup");
  expect(spaceTap).toHaveBeenCalledTimes(1);
});

test("Space held to pan is not a tap", () => {
  const { keys, key, spaceTap } = setup();
  key("keydown");
  keys.notePointer();
  key("keyup");
  expect(spaceTap).not.toHaveBeenCalled();
  key("keydown");
  key("keyup");
  expect(spaceTap).toHaveBeenCalledTimes(1);
});

test("Space away from the board is not a tap", () => {
  const { key, spaceTap } = setup();
  key("keydown", false);
  key("keyup", false);
  key("keydown");
  key("keyup", false);
  key("keyup");
  expect(spaceTap).not.toHaveBeenCalled();
});

test("F fits from a button off the board, not while typing", () => {
  const fit = vi.fn();
  createBoardKeys({ abort: vi.fn(), fit }).listen();
  const press = (tag: string) => {
    const event = new Event("keydown");
    const target = new FakeElement(false, tag);
    Object.defineProperties(event, { code: { value: "KeyF" }, target: { value: target } });
    events.dispatchEvent(event);
  };
  press("input");
  press("div");
  expect(fit).not.toHaveBeenCalled();
  press("button");
  expect(fit).toHaveBeenCalledTimes(1);
});
