import { expect, test } from "vitest";
import { maskBytes } from "./shading-mask";

const grid = { first: { x: 0, y: 0 }, step: 25, columns: 3, rows: 2 };

test("a legal cell is opaque, any other is clear", () => {
  const bytes = maskBytes({ ...grid, cells: "#....#" });
  expect(bytes).toHaveLength(24);
  const alpha = [0, 1, 2, 3, 4, 5].map((cell) => bytes[cell * 4 + 3]);
  expect(alpha).toEqual([255, 0, 0, 0, 0, 255]);
});

test("cells that do not fill the grid are a bug", () => {
  expect(() => maskBytes({ ...grid, cells: "#" })).toThrow();
});
