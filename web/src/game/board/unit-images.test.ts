import { describe, expect, it } from "vitest";
import { unitImages } from "./unit-images";

describe("unit images", () => {
  const images = unitImages({
    "./unit-images/marine.webp": "/assets/marine.webp",
    "./unit-images/siege_tank.webp": "/assets/tank.webp",
    "./unit-images/siege_tank.siege.webp": "/assets/sieged.webp",
  });

  it("finds a profile's image by its file name", () => {
    expect(images("marine", false)).toBe("/assets/marine.webp");
  });

  it("swaps the image in Siege Mode", () => {
    expect(images("siege_tank", false)).toBe("/assets/tank.webp");
    expect(images("siege_tank", true)).toBe("/assets/sieged.webp");
  });

  it("keeps the normal image for a profile with no siege image", () => {
    expect(images("marine", true)).toBe("/assets/marine.webp");
  });

  it("has no image for a profile without a file", () => {
    expect(images("zealot", false)).toBeUndefined();
  });
});
