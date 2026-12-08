// The engine's move shading as a tinted image: one pixel per sampled point.
import type { Shading } from "../../gen/engine";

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
