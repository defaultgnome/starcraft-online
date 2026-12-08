import { expect, test } from "vitest";
import type { PointerInput } from "../page/interaction";
import { createGrabber } from "./grabber";
import type { Sight } from "./model";

const input = (x: number, y: number, button: number): PointerInput => ({
  world: { x, y },
  screen_x: 0,
  screen_y: 0,
  button,
  shift: false,
  alt: false,
});

function setup() {
  let sight: Sight = {
    a: { x: 100, y: 100 },
    b: { x: 900, y: 100 },
    radius: 1,
    size: 1,
    flying: false,
  };
  const grabber = createGrabber({
    sight: () => sight,
    reach: () => 20,
    place: (world) => ({ x: Math.round(world.x), y: Math.round(world.y) }),
    move: (which, to) => {
      sight = { ...sight, [which]: to };
    },
  });
  return { grabber, sight: () => sight };
}

test("a drag follows moves that report button -1, as real browsers do", () => {
  const { grabber, sight } = setup();
  expect(grabber.handle("down", input(105, 100, 0))).toBe(true);
  expect(grabber.handle("move", input(300, 200, -1))).toBe(true);
  expect(sight().a).toEqual({ x: 300, y: 200 });
  expect(grabber.handle("up", input(310, 210, 0))).toBe(true);
  expect(sight().a).toEqual({ x: 310, y: 210 });
  expect(grabber.handle("move", input(500, 500, -1))).toBe(false);
});

test("a press away from both points, or with another button, is left to the editor", () => {
  const { grabber } = setup();
  expect(grabber.handle("down", input(500, 500, 0))).toBe(false);
  expect(grabber.handle("down", input(100, 100, 1))).toBe(false);
  expect(grabber.handle("move", input(500, 500, -1))).toBe(false);
});

test("cancel drops the drag", () => {
  const { grabber, sight } = setup();
  grabber.handle("down", input(900, 100, 0));
  grabber.cancel();
  expect(grabber.handle("move", input(0, 0, -1))).toBe(false);
  expect(sight().b).toEqual({ x: 900, y: 100 });
});
