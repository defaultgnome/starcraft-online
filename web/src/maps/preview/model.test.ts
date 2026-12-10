import { expect, test } from "vitest";
import { piece, rect, stateWith } from "../editor/test-helpers";
import {
  battlefieldFrom,
  clampToBattlefield,
  lineOfSightInput,
  loadFailure,
  sightStart,
  viewpointAt,
} from "./model";

test("battlefieldFrom uses file indices and drops art", () => {
  const state = stateWith([
    piece(7, rect(0, 0, 100, 100), { art: "x.png" }),
    piece(9, rect(0, 0, 50, 50), { on: 7 }),
  ]);
  const battlefield = battlefieldFrom(state);
  expect(battlefield.terrain[1]?.on).toBe(0);
  expect(battlefield.terrain[0]).not.toHaveProperty("art");
  expect(battlefield.width).toBe(5400);
});

test("a fault names the editor piece, not the file index", () => {
  const state = stateWith([piece(4, rect(0, 0, 100, 100)), piece(8, rect(0, 0, 50, 50))]);
  const failure = loadFailure(state, { fault: "not_convex", piece: 1, access_point: null });
  expect(failure.piece).toBe(8);
  expect(failure.message).toBe("A piece is not convex. (piece 1)");
});

test("a fault without a piece selects nothing", () => {
  const failure = loadFailure(stateWith([]), {
    fault: "side_out_of_range",
    piece: null,
    access_point: null,
  });
  expect(failure.piece).toBeNull();
  expect(failure.message).toBe("A side of the battlefield is out of range.");
});

test("a stale piece index selects nothing", () => {
  expect(
    loadFailure(stateWith([]), { fault: "grass_size", piece: 3, access_point: null }).piece,
  ).toBeNull();
});

test("lineOfSightInput builds two viewpoints with no footing", () => {
  const sight = { a: { x: 1, y: 2 }, b: { x: 3, y: 4 }, radius: 49, size: 2, flying: true };
  const input = lineOfSightInput(battlefieldFrom(stateWith([])), sight);
  expect(input.a).toEqual({
    circle: { centre: { x: 1, y: 2 }, radius: 49, half_spine: 0, facing: 0, cross: false },
    size: 2,
    flying: true,
    footing: null,
  });
  expect(input.b.circle.centre).toEqual({ x: 3, y: 4 });
});

test("a dragged viewpoint is rounded and kept on the battlefield", () => {
  const state = stateWith([], 1000, 500);
  expect(clampToBattlefield(state, { x: -20.4, y: 700.6 })).toEqual({ x: 0, y: 500 });
  expect(clampToBattlefield(state, { x: 10.5, y: 20.2 })).toEqual({ x: 11, y: 20 });
});

test("sightStart is symmetric", () => {
  expect(sightStart(stateWith([], 1000, 500))).toEqual({
    a: { x: 250, y: 250 },
    b: { x: 750, y: 250 },
  });
});

test("viewpointAt picks the nearest within reach", () => {
  const sight = { a: { x: 0, y: 0 }, b: { x: 100, y: 0 }, radius: 1, size: 1, flying: false };
  expect(viewpointAt(sight, { x: 90, y: 0 }, 20)).toBe("b");
  expect(viewpointAt(sight, { x: 5, y: 0 }, 20)).toBe("a");
  expect(viewpointAt(sight, { x: 50, y: 50 }, 20)).toBeNull();
});
