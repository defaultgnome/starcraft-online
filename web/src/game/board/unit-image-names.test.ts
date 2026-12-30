import { describe, expect, it } from "vitest";
import { imageNameProblems, type ProfileData } from "./unit-image-names";

const committed = Object.keys(import.meta.glob("./unit-images/*"))
  .map((path) => path.slice(path.lastIndexOf("/") + 1))
  .filter((file) => file !== "README.md");

const releases = Object.values(
  import.meta.glob<ProfileData>("../../../public/data/data-*.json", {
    eager: true,
    import: "default",
  }),
);

const fixture: ProfileData = {
  units: [
    { id: "marine", weapons: [{ keywords: [] }] },
    { id: "siege_tank", weapons: [{ keywords: [{ siege_mode: {} }] }] },
  ],
};

describe("unit image names", () => {
  it("accepts a profile id, and a siege name for a Unit with a Siege Mode weapon", () => {
    const files = ["marine.webp", "siege_tank.png", "siege_tank.siege.jpg"];
    expect(imageNameProblems(files, [fixture])).toEqual([]);
  });

  it("names every file that is no profile, or a siege image with no Siege Mode", () => {
    const files = ["marin.webp", "Marine.webp", "marine.siege.webp", "marine.webp"];
    expect(imageNameProblems(files, [fixture])).toEqual([
      "marin.webp: no such profile",
      "Marine.webp: no such profile",
      "marine.siege.webp: marine has no Siege Mode",
    ]);
  });

  it("names both files that would write the same image", () => {
    expect(imageNameProblems(["marine.png", "marine.jpg"], [fixture])).toEqual([
      "marine.png and marine.jpg: both would be marine.webp",
    ]);
  });

  it("finds only usable webp files among the committed images", () => {
    expect(releases.length).toBeGreaterThan(0);
    expect(committed.filter((file) => !file.endsWith(".webp"))).toEqual([]);
    expect(imageNameProblems(committed, releases)).toEqual([]);
  });
});
