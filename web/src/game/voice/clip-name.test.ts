import { describe, expect, it } from "vitest";
import { clipNameError, voiceNames } from "./clip-name.ts";

// Every Rules Version's Units, as the importer reads them.
const releases = import.meta.glob<{ units: { id: string }[] }>("../../../public/data/data-*.json", {
  eager: true,
});
const voices = voiceNames(
  Object.values(releases).flatMap((release) => release.units.map((unit) => unit.id)),
);

describe("clip names", () => {
  it("accepts a voice, an action and a clip number", () => {
    expect(clipNameError("marine.select.1.mp3", voices)).toBeNull();
    expect(clipNameError("nova.death.12.mp3", voices)).toBeNull();
  });

  it("says what is wrong with any other name", () => {
    expect(clipNameError("marin.select.1.mp3", voices)).toBe("unknown unit marin");
    expect(clipNameError("nova_assault.select.1.mp3", voices)).toBe("unknown unit nova_assault");
    const shape = "not <unit>.<action>.<number>.mp3";
    for (const name of ["marine.taunt.1.mp3", "marine.select.mp3", "marine.select.01.mp3"]) {
      expect(clipNameError(name, voices)).toBe(shape);
    }
  });

  it("finds every file in the folder validly named", () => {
    const files = Object.keys(import.meta.glob(["./clips/*", "!./clips/README.md"]));
    const wrong = files.filter((path) => clipNameError(path.slice("./clips/".length), voices));
    expect(wrong).toEqual([]);
  });
});
