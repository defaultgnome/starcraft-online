import { expect, test, vi } from "vitest";
import type { Unit } from "../../gen/engine";
import { createUnitImages } from "./unit-image-cache";
import { unitImages } from "./unit-images";

const lookup = unitImages({
  "./unit-images/siege_tank.webp": "/assets/tank.webp",
  "./unit-images/siege_tank.siege.webp": "/assets/sieged.webp",
});

const tank = (siege_mode: boolean, profile = "siege_tank") =>
  ({ profile, statuses: { siege_mode } }) as Unit;

function setup() {
  const elements: HTMLImageElement[] = [];
  const loaded = vi.fn();
  const images = createUnitImages(lookup, loaded, () => {
    const element = {} as HTMLImageElement;
    elements.push(element);
    return element;
  });
  const finish = (index: number, event: "onload" | "onerror") => {
    const element = elements[index] as unknown as Record<string, () => void>;
    element[event]?.();
  };
  return { images, elements, loaded, finish };
}

test("an image shows once it has loaded, and its arrival asks for a redraw", () => {
  const { images, elements, loaded, finish } = setup();
  expect(images(tank(false))).toBeUndefined();
  expect(images(tank(false))).toBeUndefined();
  expect(elements.map((element) => element.src)).toEqual(["/assets/tank.webp"]);
  finish(0, "onload");
  expect(loaded).toHaveBeenCalledTimes(1);
  expect(images(tank(false))).toBe(elements[0]);
});

test("Siege Mode swaps the image", () => {
  const { images, elements, finish } = setup();
  images(tank(false));
  images(tank(true));
  finish(0, "onload");
  finish(1, "onload");
  expect(elements[1]?.src).toBe("/assets/sieged.webp");
  expect(images(tank(true))).toBe(elements[1]);
  expect(images(tank(false))).toBe(elements[0]);
});

test("a Unit with no image file loads nothing", () => {
  const { images, elements } = setup();
  expect(images(tank(false, "zealot"))).toBeUndefined();
  expect(elements).toEqual([]);
});

test("an image that fails to load is reported once and never retried", () => {
  const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
  const { images, elements, loaded, finish } = setup();
  images(tank(false));
  finish(0, "onerror");
  expect(images(tank(false))).toBeUndefined();
  expect(elements).toHaveLength(1);
  expect(loaded).not.toHaveBeenCalled();
  expect(warn).toHaveBeenCalledTimes(1);
  warn.mockRestore();
});
