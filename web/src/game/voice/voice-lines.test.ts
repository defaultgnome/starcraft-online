import { describe, expect, it } from "vitest";
import { voiceLines } from "./voice-lines.ts";

describe("voice lines", () => {
  const lines = voiceLines({
    "./clips/marine.select.10.mp3": "/assets/c.mp3",
    "./clips/marine.select.2.mp3": "/assets/b.mp3",
    "./clips/marine.select.1.mp3": "/assets/a.mp3",
    "./clips/marine.death.1.mp3": "/assets/d.mp3",
    "./clips/nova.move.1.mp3": "/assets/n.mp3",
  });

  it("gathers a unit's clips for an action in clip-number order", () => {
    expect(lines("marine", "select")).toEqual({
      key: "marine.select",
      urls: ["/assets/a.mp3", "/assets/b.mp3", "/assets/c.mp3"],
    });
    expect(lines("marine", "death")?.urls).toEqual(["/assets/d.mp3"]);
  });

  it("gives both Novas one rotation", () => {
    expect(lines("nova_assault", "move")).toEqual({ key: "nova.move", urls: ["/assets/n.mp3"] });
    expect(lines("nova_stealth", "move")).toEqual(lines("nova_assault", "move"));
  });

  it("is silent for an action or a unit without files", () => {
    expect(lines("marine", "attack")).toBeNull();
    // A variant never borrows the voice of the unit it is a version of.
    expect(lines("raynors_raider", "select")).toBeNull();
    expect(voiceLines({})("marine", "select")).toBeNull();
  });
});
