import { describe, expect, it } from "vitest";
import type { DeploymentCard } from "../../gen/data";
import { all_markers, all_zones, cardFits, deploymentPreview } from "./deployment";

const skirmish = { width: 3600, height: 3600 };

function card(id: string, side_inches: number, x: number): DeploymentCard {
  return {
    id: id as DeploymentCard["id"],
    name: id,
    engagement_scale: "skirmish",
    battlefield_width_inches: side_inches,
    battlefield_height_inches: 36,
    zone_of_influence_depth_inches: 6,
    entry_edges: [{ colour: "red", side: "top", from_inches: 0, to_inches: 12 }],
    mission_markers: [{ x_inches: x, y_inches: 18 }, null, null, null, null],
  };
}

const cards = [card("acropolis", 36, 6), card("breach", 36, 6), card("gauntlet", 54, 30)];

describe("deployment preview", () => {
  it("shows the chosen card's zones and markers", () => {
    const shown = deploymentPreview(cards, "acropolis", skirmish);
    expect(shown?.zones.map((zone) => zone.zone)).toEqual([
      { min: { x: 0, y: 0 }, max: { x: 1200, y: 600 } },
    ]);
    expect(shown?.markers).toEqual([{ x: 600, y: 1800 }]);
  });

  it("shows every marker spot once, from the cards of this battlefield size", () => {
    const shown = deploymentPreview(cards, all_markers, skirmish);
    expect(shown).toEqual({ zones: [], markers: [{ x: 600, y: 1800 }] });
  });

  it("stacks every fitting card's zones and markers, each once", () => {
    const shown = deploymentPreview(cards, all_zones, skirmish);
    expect(shown?.zones).toEqual(deploymentPreview(cards, "acropolis", skirmish)?.zones);
    expect(shown?.markers).toEqual([{ x: 600, y: 1800 }]);
    expect(shown?.stacked).toBe(true);
  });

  it("shows nothing for no choice or a card of another size", () => {
    expect(deploymentPreview(cards, "", skirmish)).toBeNull();
    expect(deploymentPreview(cards, "gauntlet", skirmish)).toBeNull();
    expect(cardFits(card("gauntlet", 54, 30), skirmish)).toBe(false);
  });
});
