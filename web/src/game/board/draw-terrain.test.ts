import { expect, test } from "vitest";
import type { GameView } from "../../gen/engine";
import type { BoardPalette } from "./board-palette";
import { drawControlAreas, drawGridScale, drawMarkers } from "./draw-terrain";

// One pixel per world unit: screen points are world points.
const camera = { scale: 1, offset_x: 0, offset_y: 0 };
const palette = { hint: "hint", text: "text" } as BoardPalette;

function recorder() {
  const arcs: number[][] = [];
  const texts: string[] = [];
  const ctx = {
    arc: (x: number, y: number, radius: number) => arcs.push([x, y, radius]),
    fillText: (text: string) => texts.push(text),
    beginPath: () => {},
    stroke: () => {},
    fill: () => {},
    setLineDash: () => {},
  } as unknown as CanvasRenderingContext2D;
  return { ctx, arcs, texts };
}

test("a Mission Marker's control area reaches 3 inches past its 32 mm base", () => {
  const { ctx, arcs } = recorder();
  const view = {
    deployment: 0,
    markers: [{ position: { x: 1000, y: 800 }, on_battlefield: true, controller: null }],
  } as unknown as GameView;
  drawControlAreas(ctx, camera, palette, view, []);
  expect(arcs).toEqual([[1000, 800, 363]]);
});

test("a drafted Deployment Card's marker spots have control areas too", () => {
  const { ctx, arcs } = recorder();
  const view = { deployment: null } as unknown as GameView;
  drawControlAreas(ctx, camera, palette, view, [{ x: 500, y: 600 }]);
  expect(arcs).toEqual([[500, 600, 363]]);
});

test("the grid scale numbers every inch along the top and the left edge", () => {
  const { ctx, texts } = recorder();
  drawGridScale(ctx, camera, palette, { width: 300, height: 200 });
  expect(texts).toEqual(['1"', '2"', '3"', '1"', '2"']);
});

test("a zoomed-out grid scale skips inches rather than crowd them", () => {
  const { ctx, texts } = recorder();
  drawGridScale(ctx, { ...camera, scale: 0.05 }, palette, { width: 1500, height: 0 });
  expect(texts).toEqual(['5"', '10"', '15"']);
});

test("the left edge, whose numbers are only 9px tall, thins later than the top", () => {
  const { ctx, texts } = recorder();
  drawGridScale(ctx, { ...camera, scale: 0.12 }, palette, { width: 400, height: 300 });
  expect(texts).toEqual(['2"', '4"', '1"', '2"', '3"']);
});

test("a Mission Marker is outlined in its Colour and filled in its controller's", () => {
  const painted: [string, string][] = [];
  const state = { fillStyle: "", strokeStyle: "" };
  const ctx = Object.assign(state, {
    arc: () => {},
    beginPath: () => {},
    setLineDash: () => {},
    stroke: () => painted.push(["stroke", state.strokeStyle]),
    fill: () => painted.push(["fill", state.fillStyle]),
  }) as unknown as CanvasRenderingContext2D;
  const seats = {
    hint: "hint",
    seat: {
      red: { fill: "red-fill", edge: "red-edge" },
      blue: { fill: "blue-fill", edge: "blue-edge" },
    },
  } as unknown as BoardPalette;
  const at = { position: { x: 0, y: 0 }, on_battlefield: true, activated: true, controller: null };
  const view = {
    deployment: 0,
    players: [{ colour: "blue" }, { colour: "red" }],
    // Marker 2 is off the table: the others keep their numbers.
    markers: [
      { ...at, controller: 0 },
      { ...at, on_battlefield: false },
      { ...at },
      { ...at },
      { ...at },
    ],
  } as unknown as GameView;
  drawMarkers(ctx, camera, seats, view);
  expect(painted).toEqual([
    ["fill", "blue-fill"],
    ["stroke", "red-edge"],
    ["fill", "hint"],
    ["stroke", "red-edge"],
    ["fill", "hint"],
    ["stroke", "blue-edge"],
    ["fill", "hint"],
    ["stroke", "hint"],
  ]);
});
