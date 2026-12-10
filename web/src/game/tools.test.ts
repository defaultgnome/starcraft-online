import { describe, expect, it } from "vitest";
import { onBoardSurface, toolForKey } from "./tools";

const controls = {
  ruler: "Tab",
  line_of_sight: "KeyS",
  grid: "KeyG",
  zones: "KeyZ",
};
const press = { code: "KeyS", in_input: false, on_board: false, modified: false };

describe("toolForKey", () => {
  it("finds the bound tool", () => {
    expect(toolForKey(controls, press)).toBe("line_of_sight");
  });

  it("finds the Zones tool on its key", () => {
    expect(toolForKey(controls, { ...press, code: "KeyZ" })).toBe("zones");
  });

  it("ignores typing, modified keys and unbound keys", () => {
    expect(toolForKey(controls, { ...press, in_input: true })).toBeNull();
    expect(toolForKey(controls, { ...press, modified: true })).toBeNull();
    expect(toolForKey(controls, { ...press, code: "KeyQ" })).toBeNull();
  });

  it("takes Tab only while the board has focus, so focus can still move", () => {
    expect(toolForKey(controls, { ...press, code: "Tab" })).toBeNull();
    expect(toolForKey(controls, { ...press, code: "Tab", on_board: true })).toBe("ruler");
  });
});

describe("onBoardSurface", () => {
  it("is the board itself, not a control inside it", () => {
    const matching = (selector: string) =>
      ({ matches: (query: string) => query.split(", ").includes(selector) }) as unknown as Element;
    expect(onBoardSurface(matching("[data-board]"))).toBe(true);
    expect(onBoardSurface(matching("[data-board] canvas"))).toBe(true);
    expect(onBoardSurface(matching("button"))).toBe(false);
    expect(onBoardSurface(null)).toBe(false);
  });
});
