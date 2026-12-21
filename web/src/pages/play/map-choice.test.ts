import { expect, test } from "vitest";
import { mapAfter, mapScale, mapsFor, sizeLabel } from "./map-choice";

const standard = { id: "hollowmere_divide", width: 5400, height: 3600 } as const;
const small = { id: "default_skirmish", width: 3600, height: 3600 } as const;
const cards = [
  { engagement_scale: "standard", battlefield_width_inches: 54, battlefield_height_inches: 36 },
  { engagement_scale: "skirmish", battlefield_width_inches: 36, battlefield_height_inches: 36 },
] as const;

test("a scale offers the maps of its Deployment Cards' size", () => {
  const maps = [standard, small];
  expect(mapsFor(maps, cards, { scale: "standard" })).toEqual([standard]);
  expect(mapsFor(maps, cards, { scale: "skirmish" })).toEqual([small]);
  expect(mapsFor([standard], cards, { scale: "skirmish" })).toEqual([]);
});

test("Custom limits are no Engagement Scale: every map is offered", () => {
  const limits = { custom: { minerals_max: 1500, gas_max: 100 } };
  expect(mapsFor([standard, small], cards, limits)).toEqual([standard, small]);
});

test("the chosen map stays while it is offered, else the first offered takes over", () => {
  expect(mapAfter("hollowmere_divide", [standard])).toBe("hollowmere_divide");
  expect(mapAfter("hollowmere_divide", [])).toBe("hollowmere_divide");
  expect(mapAfter("hollowmere_divide", [small])).toBe("default_skirmish");
});

test("a map's size reads in inches", () => {
  expect(sizeLabel(standard)).toBe("54″ × 36″");
});

test("a map's scale is that of the Deployment Cards of its size", () => {
  expect(mapScale(standard, cards)).toBe("standard");
  expect(mapScale(small, cards)).toBe("skirmish");
  expect(mapScale({ width: 1, height: 1 }, cards)).toBeNull();
});
