import { describe, expect, it } from "vitest";
import { cursorFor } from "./cursor";

describe("cursorFor", () => {
  it("shows the tool, with panning and moving taking over", () => {
    const idle = { gesture: "idle", space_held: false } as const;
    expect(cursorFor({ ...idle, tool: "select" })).toBe("default");
    expect(cursorFor({ ...idle, tool: "polygon" })).toBe("crosshair");
    expect(cursorFor({ ...idle, tool: "access" })).toBe("crosshair");
    expect(cursorFor({ ...idle, tool: "polygon", space_held: true })).toBe("grab");
    expect(cursorFor({ tool: "polygon", gesture: "pan", space_held: true })).toBe("grabbing");
    expect(cursorFor({ tool: "select", gesture: "move", space_held: false })).toBe("move");
  });
});
