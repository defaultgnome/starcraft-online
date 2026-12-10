import { describe, expect, it } from "vitest";
import type { DeploymentCard } from "../../gen/data";
import type { GameView, Unit } from "../../gen/engine";
import { unitAt } from "./test-units";
import { type EdgeZone, markerPositions, ownInReserves, zonesOf, zonesShown } from "./zones";

type Side = "top" | "bottom" | "left" | "right";

const card = (edges: DeploymentCard["entry_edges"]): DeploymentCard => ({
  id: "breach",
  name: "Breach",
  engagement_scale: "standard",
  battlefield_width_inches: 60,
  battlefield_height_inches: 44,
  zone_of_influence_depth_inches: 6,
  entry_edges: edges,
  mission_markers: [{ x_inches: 30, y_inches: 22 }, null, null, null, null],
});
const field = { width: 6000, height: 4400 };
const edge = (side: Side, colour: "red" | "blue" = "red") => ({
  colour,
  side,
  from_inches: 10,
  to_inches: 30,
});
const only = (side: Side) => zonesOf(card([edge(side)]), field, [null, null])[0] as EdgeZone;

describe("zonesOf", () => {
  it("top: the edge on y 0, the zone reaching down", () => {
    const { edge: segment, zone } = only("top");
    expect(segment).toEqual({ a: { x: 1000, y: 0 }, b: { x: 3000, y: 0 } });
    expect(zone).toEqual({ min: { x: 1000, y: 0 }, max: { x: 3000, y: 600 } });
  });

  it("bottom: the edge on the far y, the zone reaching up", () => {
    const { edge: segment, zone } = only("bottom");
    expect(segment).toEqual({ a: { x: 1000, y: 4400 }, b: { x: 3000, y: 4400 } });
    expect(zone).toEqual({ min: { x: 1000, y: 3800 }, max: { x: 3000, y: 4400 } });
  });

  it("left: the edge on x 0, the zone reaching right", () => {
    const { edge: segment, zone } = only("left");
    expect(segment).toEqual({ a: { x: 0, y: 1000 }, b: { x: 0, y: 3000 } });
    expect(zone).toEqual({ min: { x: 0, y: 1000 }, max: { x: 600, y: 3000 } });
  });

  it("right: the edge on the far x, the zone reaching left", () => {
    const { edge: segment, zone } = only("right");
    expect(segment).toEqual({ a: { x: 6000, y: 1000 }, b: { x: 6000, y: 3000 } });
    expect(zone).toEqual({ min: { x: 5400, y: 1000 }, max: { x: 6000, y: 3000 } });
  });

  it("names the seat holding the edge's Colour, none before Colours are set", () => {
    const edges = card([edge("top", "red"), edge("bottom", "blue")]);
    expect(zonesOf(edges, field, ["blue", "red"]).map((z) => z.owner)).toEqual([1, 0]);
    expect(zonesOf(edges, field, [null, null]).map((z) => z.owner)).toEqual([null, null]);
  });

  it("uses the card's own depth", () => {
    const deep = { ...card([edge("top")]), zone_of_influence_depth_inches: 9 };
    expect(zonesOf(deep, field, [null, null])[0]?.zone.max.y).toBe(900);
  });
});

describe("markerPositions", () => {
  it("lists the placed Mission Markers in world units", () => {
    expect(markerPositions(card([]))).toEqual([{ x: 3000, y: 2200 }]);
  });
});

describe("ownInReserves", () => {
  const view = (...units: Unit[]) => ({ units }) as GameView;

  it("counts an undeployed own Unit, even one that still has Models", () => {
    const back = unitAt(1, [[100, 100]], { owner: 0, deployed: false });
    expect(ownInReserves(view(back), 0)).toBe(true);
  });

  it("ignores deployed, destroyed and the other seat's Units", () => {
    const placed = unitAt(1, [[100, 100]], { owner: 0, deployed: true });
    const dead = unitAt(2, [], { owner: 0, deployed: false, destroyed: true });
    const theirs = unitAt(3, [], { owner: 1, deployed: false });
    expect(ownInReserves(view(placed, dead, theirs), 0)).toBe(false);
  });
});

describe("zonesShown", () => {
  const off = { tool: false, draft: null, deploy_pick: false, round: 2, own_in_reserves: false };

  it("the tool on shows them always", () => {
    expect(zonesShown({ ...off, tool: true })).toBe(true);
  });

  it("the tool off shows nothing in plain play", () => {
    expect(zonesShown(off)).toBe(false);
  });

  it("the tool off shows them for a Deployment draft, not a Mission draft", () => {
    expect(zonesShown({ ...off, draft: "remove_deployment" })).toBe(true);
    expect(zonesShown({ ...off, draft: "pick_deployment" })).toBe(true);
    expect(zonesShown({ ...off, draft: "pick_mission" })).toBe(false);
  });

  it("the tool off shows them while a Deploy pick is open", () => {
    expect(zonesShown({ ...off, deploy_pick: true })).toBe(true);
  });

  it("the tool off shows them in round 1 with an own Unit in Reserves only", () => {
    expect(zonesShown({ ...off, round: 1, own_in_reserves: true })).toBe(true);
    expect(zonesShown({ ...off, round: 1 })).toBe(false);
    expect(zonesShown({ ...off, round: 2, own_in_reserves: true })).toBe(false);
  });
});
