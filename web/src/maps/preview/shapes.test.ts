import { expect, test } from "vitest";
import type { Clearance, ClearanceObstacles } from "../../gen/engine";
import { piece, rect, stateWith } from "../editor/test-helpers";
import { clearanceShapes, sightShapes } from "./shapes";

const p = (x: number, y: number) => ({ x, y });
const segment = { a: p(0, 0), b: p(100, 0) };
const empty: Clearance = { gap_width: 100, closures: [], edges: [], portals: [] };

test("clearance draws the chosen size with a role per kind", () => {
  const state = stateWith([piece(0, rect(0, 0, 100, 100), { kind: "wall" })]);
  const result: ClearanceObstacles = {
    walls: [0],
    small: {
      gap_width: 100,
      closures: [segment],
      edges: [{ piece: 0, segment }],
      portals: [
        { piece: 0, segment, inner: 0, outer: null, usable: true },
        { piece: 0, segment, inner: 0, outer: null, usable: false },
      ],
    },
    large: empty,
  };
  const roles = clearanceShapes(state, result, "small").map((shape) => shape.role);
  expect(roles).toEqual(["wall", "edge", "portal_usable", "portal_unusable", "closure"]);
  expect(clearanceShapes(state, result, "large").map((shape) => shape.role)).toEqual(["wall"]);
});

test("a visible sight draws a green line and the viewpoints", () => {
  const sight = { a: p(0, 0), b: p(500, 0), radius: 1, size: 1, flying: false };
  const line = { a: p(0, 10), b: p(500, 10) };
  const shapes = sightShapes(stateWith([]), sight, {
    visible: true,
    dead_zone: false,
    blockers: [],
    line,
  });
  expect(shapes[0]).toEqual({ kind: "line", role: "sight_clear", ...line });
  expect(shapes.filter((shape) => shape.role === "viewpoint")).toHaveLength(2);
});

test("a blocked sight draws red between the centres and outlines the blockers", () => {
  const state = stateWith([piece(0, rect(200, -50, 300, 50), { kind: "wall" })]);
  const sight = { a: p(0, 0), b: p(500, 0), radius: 1, size: 1, flying: false };
  const shapes = sightShapes(state, sight, {
    visible: false,
    dead_zone: false,
    blockers: [0],
    line: null,
  });
  expect(shapes.map((shape) => shape.role)).toEqual([
    "cover",
    "blocker",
    "sight_blocked",
    "viewpoint",
    "viewpoint",
  ]);
  expect(shapes[2]).toEqual({ kind: "line", role: "sight_blocked", a: p(0, 0), b: p(500, 0) });
});

test("a visible sight draws cover neutrally and nothing red", () => {
  const state = stateWith([piece(0, rect(200, 400, 300, 500), { kind: "wall" })]);
  const sight = { a: p(0, 0), b: p(500, 0), radius: 1, size: 1, flying: false };
  const line = { a: p(0, 0), b: p(500, 0) };
  const shapes = sightShapes(state, sight, {
    visible: true,
    dead_zone: false,
    blockers: [0],
    line,
  });
  expect(shapes.map((shape) => shape.role)).toEqual([
    "cover",
    "sight_clear",
    "viewpoint",
    "viewpoint",
  ]);
});

test("only blockers on the centre line are red", () => {
  const state = stateWith([
    piece(0, rect(200, -50, 300, 50), { kind: "wall" }),
    piece(1, rect(200, 400, 300, 500), { kind: "wall" }),
  ]);
  const sight = { a: p(0, 0), b: p(500, 0), radius: 1, size: 1, flying: false };
  const shapes = sightShapes(state, sight, {
    visible: false,
    dead_zone: false,
    blockers: [0, 1],
    line: null,
  });
  expect(shapes.filter((shape) => shape.role === "blocker")).toHaveLength(1);
  expect(shapes.filter((shape) => shape.role === "cover")).toHaveLength(2);
});
