import { describe, expect, it } from "vitest";
import type { ContentData } from "../gen/data";
import { type NamedUnit, unitLabel } from "./unit-name";

const content = { units: [{ id: "zergling", name: "Zergling" }] } as unknown as ContentData;
const plain = {
  burrowed: false,
  hidden: false,
  siege_mode: false,
  stationary: false,
  shielded: false,
  infestation: false,
};
const unit = (statuses: Partial<typeof plain>, sources: string[] = []): NamedUnit =>
  ({
    profile: "zergling",
    statuses: { ...plain, ...statuses },
    effects: sources.map((source) => ({ source })),
  }) as unknown as NamedUnit;

describe("unitLabel", () => {
  it("is the printed name for a Unit with no status", () => {
    expect(unitLabel(content, unit({}))).toBe("Zergling");
  });

  it("puts each status in brackets after the name", () => {
    expect(unitLabel(content, unit({ burrowed: true }))).toBe("Zergling (burrowed)");
    for (const source of ["stimpack", "super_stimpack", "commando_stimpack"]) {
      expect(unitLabel(content, unit({}, [source]))).toBe("Zergling (stimmed)");
    }
    expect(unitLabel(content, unit({ infestation: true }))).toBe("Zergling (infested)");
    expect(unitLabel(content, unit({ siege_mode: true }))).toBe("Zergling (sieged)");
  });

  it("lists several statuses in one bracket", () => {
    expect(unitLabel(content, unit({ burrowed: true, infestation: true }))).toBe(
      "Zergling (burrowed, infested)",
    );
  });

  it("falls back to the profile id when the content has no name", () => {
    expect(unitLabel({ units: [] } as unknown as ContentData, unit({}))).toBe("zergling");
  });
});
