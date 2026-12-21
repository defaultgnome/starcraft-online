// The engine's move shading as a tinted image: one pixel per sampled point.
import type { Base, Shading } from "../../gen/engine";
import { baseHalfWidth, baseReach, distanceToSpine, spinesOf } from "./base-shape";

const cache = new WeakMap<Shading, { colour: string; canvas: HTMLCanvasElement }>();

export function maskBytes(shading: Shading): Uint8ClampedArray<ArrayBuffer> {
  const { columns, rows, cells } = shading;
  if (cells.length !== columns * rows) throw new Error("The shading does not fill its grid.");
  const bytes = new Uint8ClampedArray(cells.length * 4);
  for (let cell = 0; cell < cells.length; cell++) {
    // The colour comes from the tint: only the alpha matters.
    if (cells[cell] === "#") bytes.fill(255, cell * 4, cell * 4 + 4);
  }
  return bytes;
}

/**
 * The shading of legal centres grown by the Base, facing `facing`: everywhere some part of it can
 * end. For drawing only, since a `#` here is no longer a legal centre.
 */
export function grownShading(shading: Shading, base: Base, facing: number): Shading {
  const { first, step, columns, rows, cells } = shading;
  // Half a step over, or a small Base under-shows by a whole cell.
  const slack = step / 2;
  const margin = Math.floor((baseReach(base) + slack) / step);
  const spines = spinesOf(base, { x: 0, y: 0 }, facing);
  const near = baseHalfWidth(base) + slack;
  const offsets: [number, number][] = [];
  for (let j = -margin; j <= margin; j++) {
    for (let i = -margin; i <= margin; i++) {
      const point = { x: i * step, y: j * step };
      if (spines.some((spine) => distanceToSpine(point, spine) <= near)) offsets.push([i, j]);
    }
  }
  const wide = columns + 2 * margin;
  const tall = rows + 2 * margin;
  const grown = new Array<string>(wide * tall).fill(".");
  for (let cell = 0; cell < cells.length; cell++) {
    if (cells[cell] !== "#") continue;
    const x = (cell % columns) + margin;
    const y = Math.floor(cell / columns) + margin;
    for (const [i, j] of offsets) grown[(y + j) * wide + x + i] = "#";
  }
  return {
    first: { x: first.x - margin * step, y: first.y - margin * step },
    step,
    columns: wide,
    rows: tall,
    cells: grown.join(""),
    base: shading.base,
  };
}

export function shadingCanvas(shading: Shading, colour: string): HTMLCanvasElement {
  const cached = cache.get(shading);
  if (cached !== undefined && cached.colour === colour) return cached.canvas;
  const canvas = document.createElement("canvas");
  canvas.width = shading.columns;
  canvas.height = shading.rows;
  const context = canvas.getContext("2d");
  if (context === null) throw new Error("No 2D canvas.");
  const image = new ImageData(maskBytes(shading), shading.columns, shading.rows);
  context.putImageData(image, 0, 0);
  context.globalCompositeOperation = "source-in";
  context.fillStyle = colour;
  context.fillRect(0, 0, shading.columns, shading.rows);
  cache.set(shading, { colour, canvas });
  return canvas;
}
