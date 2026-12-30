import { expect, test } from "vitest";
import type { Unit } from "../../gen/engine";
import type { BoardPalette } from "./board-palette";
import type { BoardScene } from "./board-state";
import { drawUnits } from "./draw-units";
import { unitAt } from "./test-units";

const camera = { scale: 1, offset_x: 0, offset_y: 0 };
const palette = {
  seat: { blue: { fill: "blue-fill", edge: "blue-edge" } },
  selection: "selection",
  text: "text",
} as unknown as BoardPalette;

const statuses = (burrowed = false) => ({ burrowed }) as Unit["statuses"];
const marine = unitAt(1, [[100, 100]], { profile: "marine", statuses: statuses(), damage: 0 });

/** Every call and property write on the canvas, in order. */
function recording() {
  const log: unknown[][] = [];
  const ctx = new Proxy({ globalAlpha: 1 } as Record<string, unknown>, {
    get: (state, name: string) =>
      name in state ? state[name] : (...args: unknown[]) => void log.push([name, ...args]),
    set: (state, name: string, value) => {
      state[name] = value;
      log.push([name, value]);
      return true;
    },
  }) as unknown as CanvasRenderingContext2D;
  return { ctx, log };
}

function drawn(unit: Unit, image?: CanvasImageSource, extra: Partial<BoardScene> = {}) {
  const { ctx, log } = recording();
  const scene = {
    view: { units: [unit], phase: "movement", players: [], decisions: [] },
    glide: null,
    able: [],
    marks: { leaders: new Map(), floats: [] },
    name: () => "Marine",
    shield: () => 0,
    ...extra,
  } as unknown as BoardScene;
  drawUnits(ctx, camera, palette, scene, 0, () => image);
  return log;
}

const picture = "picture" as unknown as CanvasImageSource;

test("with no image a Base is filled and edged in its seat's colours", () => {
  const log = drawn(marine);
  const base = log.slice(log.findIndex(([name]) => name === "beginPath"));
  expect(base.slice(0, 9)).toEqual([
    ["beginPath"],
    ["arc", 100, 100, 50, 0, Math.PI * 2],
    ["fillStyle", "blue-fill"],
    ["fill"],
    ["globalAlpha", 1],
    ["strokeStyle", "blue-edge"],
    ["lineWidth", 1.5],
    ["stroke"],
    ["setLineDash", []],
  ]);
  expect(log.map(([name]) => name)).not.toContain("drawImage");
});

test("an image is clipped to the Base and outlined in the seat colour, with no fill", () => {
  const log = drawn(marine, picture);
  const names = log.map(([name]) => name);
  expect(names).not.toContain("fill");
  expect(log).toContainEqual(["drawImage", "picture", 50, 50, 100, 100]);
  expect(names.indexOf("clip")).toBeLessThan(names.indexOf("drawImage"));
  expect(names.indexOf("restore")).toBeLessThan(names.indexOf("stroke"));
  expect(log).toContainEqual(["strokeStyle", "blue-fill"]);
  // A wide ring grows inwards, so the rings around the Base stay clear of it.
  expect(log).toContainEqual(["lineWidth", 6]);
  expect(log).toContainEqual(["arc", 100, 100, 48.25, 0, Math.PI * 2]);
});

test("a burrowed Unit's image is faded and its outline dashed", () => {
  const log = drawn({ ...marine, statuses: statuses(true) }, picture);
  const at = log.findIndex(([name]) => name === "drawImage");
  expect(
    log
      .slice(0, at)
      .filter(([name]) => name === "globalAlpha")
      .at(-1),
  ).toEqual(["globalAlpha", 0.4]);
  expect(log).toContainEqual(["setLineDash", [4, 3]]);
});

test("a spent Unit's image is faded", () => {
  const log = drawn({ ...marine, activated_in: "movement" }, picture);
  expect(log[0]).toEqual(["globalAlpha", 0.5]);
});

test("the selection ring still surrounds an image", () => {
  const log = drawn(marine, picture, { selected: 1 });
  expect(log).toContainEqual(["strokeStyle", "selection"]);
  expect(log).toContainEqual(["arc", 100, 100, 53, 0, Math.PI * 2]);
});

/** The value last written to `name` in `log`. */
const lastSet = (log: unknown[][], name: string) =>
  [...log].reverse().find(([written]) => written === name)?.[1];

/** The line width of the last stroke, the out-of-coherency ring's when nothing else follows. */
const lastWidth = (log: unknown[][]) =>
  lastSet(log.slice(0, log.map(([name]) => name).lastIndexOf("stroke")), "lineWidth");

test("the out-of-coherency ring keeps its width, with an image or without", () => {
  const apart = { ...marine, in_coherency: false };
  expect(lastWidth(drawn(apart, picture))).toBe(1.5);
  expect(lastWidth(drawn(apart))).toBe(1.5);
  for (const extra of [{ selected: 1 }, { able: [1] }]) {
    expect(lastWidth(drawn(apart, picture, extra))).toBe(2);
    expect(lastWidth(drawn(apart, undefined, extra))).toBe(2);
  }
  expect(lastWidth(drawn(marine, picture))).toBe(6);
  expect(lastSet(drawn(marine, picture), "lineWidth")).toBe(1.5);
});

const raven = {
  ...marine,
  models: marine.models.map((model) => ({
    ...model,
    base: { cross: { radius: 4, half_spine: 100 } },
  })),
};

test("a cross Base keeps its cross, with the image in a disc at the hub", () => {
  const plain = drawn(raven);
  const log = drawn(raven, picture);
  const hub = log.findIndex(([name]) => name === "save");
  // Everything the plain Base draws comes first, unchanged.
  expect(log.slice(0, hub)).toEqual(plain.slice(0, hub));
  expect(log.slice(0, hub).map(([name]) => name)).toContain("fill");
  expect(log.slice(hub)).toContainEqual(["arc", 100, 100, 50, 0, Math.PI * 2]);
  expect(log).toContainEqual(["drawImage", "picture", 50, 50, 100, 100]);
  expect(log.slice(hub)).toContainEqual(["strokeStyle", "blue-fill"]);
});

test("a cross Base's disc lies under the rings and fades with the Unit", () => {
  const log = drawn({ ...raven, statuses: statuses(true) }, picture, { selected: 1 });
  const at = log.findIndex(([name]) => name === "drawImage");
  expect(at).toBeLessThan(log.findIndex(([, value]) => value === "selection"));
  expect(lastSet(log.slice(0, at), "globalAlpha")).toBe(0.4);
  const spent = drawn({ ...raven, activated_in: "movement" }, picture);
  const image = spent.findIndex(([name]) => name === "drawImage");
  expect(lastSet(spent.slice(0, image), "globalAlpha")).toBe(0.5);
});
