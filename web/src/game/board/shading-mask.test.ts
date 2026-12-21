import { expect, test } from "vitest";
import { grownShading, maskBytes } from "./shading-mask";

const grid = { first: { x: 0, y: 0 }, step: 25, columns: 3, rows: 2, base: null };

test("a legal cell is opaque, any other is clear", () => {
  const bytes = maskBytes({ ...grid, cells: "#....#" });
  expect(bytes).toHaveLength(24);
  const alpha = [0, 1, 2, 3, 4, 5].map((cell) => bytes[cell * 4 + 3]);
  expect(alpha).toEqual([255, 0, 0, 0, 0, 255]);
});

test("cells that do not fill the grid are a bug", () => {
  expect(() => maskBytes({ ...grid, cells: "#" })).toThrow();
});

const spot = { first: { x: 100, y: 100 }, step: 25, columns: 1, rows: 1, cells: "#", base: null };

test("a legal centre shades the whole Base round it", () => {
  const grown = grownShading(spot, { circle: { radius: 49 } }, 0);
  expect(grown).toEqual({
    first: { x: 50, y: 50 },
    step: 25,
    columns: 5,
    rows: 5,
    cells: ".###." + "#####" + "#####" + "#####" + ".###.",
    base: null,
  });
});

test("an oval facing along x grows further along x than along y", () => {
  const base = { oval: { radius: 30, half_spine: 50 } };
  const { columns, rows, cells } = grownShading(spot, base, 0);
  const lines = Array.from({ length: rows }, (_, row) =>
    cells.slice(row * columns, (row + 1) * columns),
  );
  const wide = lines[(rows - 1) / 2] ?? "";
  const tall = lines.map((line) => line[(columns - 1) / 2]).join("");
  expect(wide.split("#").length - 1).toBe(7);
  expect(tall.split("#").length - 1).toBe(3);
});
