import { expect, test } from "vitest";
import type { BoardPalette } from "./board-palette";
import { drawZones } from "./draw-zones";
import type { ZonesDrawn } from "./zones";

const camera = { scale: 1, offset_x: 0, offset_y: 0 };
const palette = {
  hint: "hint",
  seat: { red: { fill: "red-fill", edge: "red-edge" } },
} as unknown as BoardPalette;

const drawn: ZonesDrawn = {
  zones: [
    {
      colour: "red",
      owner: 0,
      edge: { a: { x: 0, y: 0 }, b: { x: 100, y: 0 } },
      zone: { min: { x: 0, y: 0 }, max: { x: 100, y: 50 } },
    },
  ],
  markers: [],
};

/** What the zone was filled with and its Entry Edge stroked with. */
function painted(mode: "placed" | "drafted", scene = drawn) {
  const fills: unknown[] = [];
  const strokes: unknown[] = [];
  const state = { fillStyle: "", strokeStyle: "", globalAlpha: 1, lineWidth: 1, shadowBlur: 0 };
  const ctx = Object.assign(state, {
    rect: () => {},
    fill: () => fills.push([state.fillStyle, state.globalAlpha]),
    stroke: () => strokes.push([state.strokeStyle, state.lineWidth, state.shadowBlur]),
    beginPath: () => {},
    moveTo: () => {},
    lineTo: () => {},
    setLineDash: () => {},
  }) as unknown as CanvasRenderingContext2D;
  drawZones(ctx, camera, palette, scene, mode);
  return { fills, strokes, shadow_left: ctx.shadowBlur };
}

test("a drafted Deployment Card glows, in the saturated seat colour", () => {
  expect(painted("placed")).toEqual({
    fills: [["red-edge", 0.12]],
    strokes: [["red-edge", 2, 0]],
    shadow_left: 0,
  });
  expect(painted("drafted")).toEqual({
    fills: [["red-fill", 0.4]],
    strokes: [["red-fill", 6, 18]],
    shadow_left: 0,
  });
});

test("overlapping zones of one tint are filled as one layer", () => {
  const [zone] = drawn.zones;
  if (zone === undefined) throw new Error("no zone");
  const { fills, strokes } = painted("placed", { zones: [zone, zone], markers: [] });
  expect(fills).toEqual([["red-edge", 0.12]]);
  expect(strokes).toHaveLength(2);
});

test("stacked zones are outlines, with no fill and no names over the terrain", () => {
  const calls: string[] = [];
  const note = (name: string) => () => calls.push(name);
  const ctx = {
    fill: note("fill"),
    fillRect: note("fill"),
    fillText: note("name"),
    strokeRect: note("outline"),
    stroke: () => {},
    beginPath: () => {},
    moveTo: () => {},
    lineTo: () => {},
    setLineDash: () => {},
  } as unknown as CanvasRenderingContext2D;
  const zones = drawn.zones.map((zone) => ({ ...zone, owner: null }));
  drawZones(ctx, camera, palette, { zones, markers: [], stacked: true }, "preview");
  expect(calls).toEqual(["outline"]);
});
