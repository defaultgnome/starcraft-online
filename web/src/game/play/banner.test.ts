import { describe, expect, it } from "vitest";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { type Announcing, bannersOf } from "./banner";

const told: Announcing = {
  view: { units: [{ id: 1, owner: 1, profile: "marauder" }] } as unknown as GameView,
  content: { units: [{ id: "marauder", name: "Marauders" }] } as unknown as ContentData,
  names: ["Mira", "Vex"],
  seat: 0,
  effects: "full",
  game_speed_percent: 100,
};
const round: Event[] = [
  { round_started: { round: 2 } } as Event,
  { phase_started: { round: 2, phase: "movement" } },
];

describe("bannersOf", () => {
  it("joins a round and its phase in one big banner", () => {
    expect(bannersOf(round, told)).toEqual([
      { kind: "big", title: "Round 2", sub: "Movement Phase", ms: 1400 },
    ]);
  });

  it("titles every phase of a round batch with the round", () => {
    const events: Event[] = [
      { round_started: { round: 3 } } as Event,
      { phase_started: { round: 3, phase: "movement" } },
      { phase_started: { round: 3, phase: "assault" } },
    ];
    expect(bannersOf(events, told).map((banner) => banner.title)).toEqual(["Round 3", "Round 3"]);
  });

  it("leaves the round off a phase that started before it", () => {
    const events: Event[] = [
      { phase_started: { round: 2, phase: "scoring" } },
      { round_started: { round: 3 } } as Event,
      { phase_started: { round: 3, phase: "movement" } },
    ];
    expect(bannersOf(events, told)).toMatchObject([
      { title: "Scoring Phase" },
      { title: "Round 3", sub: "Movement Phase" },
    ]);
  });

  it("announces a round that no phase follows, after what came before", () => {
    const events: Event[] = [
      { phase_started: { round: 2, phase: "scoring" } },
      { round_started: { round: 3 } } as Event,
    ];
    expect(bannersOf(events, told).map((banner) => banner.title)).toEqual([
      "Scoring Phase",
      "Round 3",
    ]);
  });

  it("announces a phase alone", () => {
    expect(bannersOf(round.slice(1), told)[0]).toMatchObject({ title: "Movement Phase" });
  });

  it("tells your activation big and the opponent's small", () => {
    expect(bannersOf([{ activation_started: { player: 0 } }], told)[0]).toMatchObject({
      kind: "big",
      title: "Your activation",
    });
    expect(bannersOf([{ activation_started: { player: 1 } }], told)).toEqual([]);
    expect(bannersOf([{ unit_activated: { unit: 1 } }], told)[0]).toMatchObject({
      kind: "small",
      title: "Vex · Marauders",
    });
  });

  it("gives a spectator no activation banner of their own", () => {
    expect(bannersOf([{ activation_started: { player: 0 } }], { ...told, seat: null })).toEqual([]);
  });

  it("names draft results", () => {
    const events: Event[] = [{ deployment_set: "breach" }, { mission_set: "supply_drop" }];
    expect(bannersOf(events, told)).toMatchObject([
      { title: "Deployment: Breach" },
      { title: "Mission: Supply drop" },
    ]);
  });

  it("scales durations by game speed", () => {
    expect(bannersOf(round, { ...told, game_speed_percent: 200 })[0]?.ms).toBe(700);
  });

  it("shows none off and only small ones subtle", () => {
    const events: Event[] = [...round, { deployment_set: "breach" }];
    expect(bannersOf(events, { ...told, effects: "off" })).toEqual([]);
    expect(bannersOf(events, { ...told, effects: "subtle" })).toMatchObject([
      { kind: "small", title: "Deployment: Breach" },
    ]);
  });
});
