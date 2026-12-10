import { expect, test } from "vitest";
import { boardCursor } from "./cursor";

const rest = { space_held: false, gripping: false, over: null } as const;

test("the cursor follows the grip, then Space, then what is under the pointer", () => {
  expect(boardCursor(rest)).toBe("default");
  expect(boardCursor({ ...rest, over: "model" })).toBe("pointer");
  expect(boardCursor({ ...rest, over: "draggable" })).toBe("move");
  expect(boardCursor({ ...rest, over: "draggable", space_held: true })).toBe("grab");
  expect(boardCursor({ ...rest, space_held: true, gripping: true })).toBe("grabbing");
});
