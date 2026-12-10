import { describe, expect, it, vi } from "vitest";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { event_lines_max, eventLine, linesWith } from "./event-line";

const told = {
  view: { units: [{ id: 1, owner: 0, profile: "marine" }] } as unknown as GameView,
  content: { units: [{ id: "marine", name: "Marine" }] } as unknown as ContentData,
  names: ["Mira", "Vex"] as [string, string],
};
const line = (event: Event) => eventLine(event, told);

describe("eventLine", () => {
  it("names Units and players", () => {
    expect(line({ unit_activated: { unit: 1 } })).toBe("Mira activates Marine.");
    const moved = { unit: 1, model: 0, path: [], facing: 0 };
    expect(line({ leading_model_moved: moved })).toBe("Marine moved.");
    expect(line({ unit_deployed: { id: 9, owner: 1, profile: "marine" } as never })).toBe(
      "Vex deploys Marine.",
    );
    expect(line({ model_removed: { unit: 1, model: 0 } })).toBe("Marine lost a Model.");
    expect(line({ damage_added: { unit: 1, amount: 3, non_lethal: false } })).toBe(
      "Marine took 3 Damage.",
    );
    expect(line({ wound_applied: { unit: 1, model: 0, damage: 2 } })).toBe("Marine took 2 Damage.");
    expect(line({ charge_declared: { unit: 1, targets: [7] } })).toBe(
      "Marine declares a Charge at a Unit.",
    );
    expect(line({ charge_failed: { unit: 1 } })).toBe("The Charge of Marine failed.");
    expect(line({ player_passed: { player: 1 } })).toBe("Vex passed.");
    expect(
      line({ victory_points_scored: { player: 0, amount: 2, supply: false, marker: null } }),
    ).toBe("Mira scored 2 VP.");
    expect(
      line({ victory_points_scored: { player: 0, amount: 1, supply: false, marker: 1 } }),
    ).toBe("Mira scored 1 VP at Mission Marker 2.");
    expect(
      line({ victory_points_scored: { player: 0, amount: 1, supply: true, marker: null } }),
    ).toBe("Mira scored 1 VP for a destroyed Supply.");
  });

  it("tells a roll with its successes", () => {
    const hit = { results: [5, 2], player: 1, purpose: "hit" as const, target_number: 4 };
    expect(line({ dice_rolled: hit })).toBe("Vex, Hit Roll: 5, 2 (4+, 1 success).");
    const marker = { results: [3], player: null, purpose: "marker" as const, target_number: null };
    expect(line({ dice_rolled: marker })).toBe("Marker Roll: 3.");
  });

  it("keeps the faces to itself while the tray still tumbles", () => {
    const hit = { results: [5, 2], player: 1, purpose: "hit" as const, target_number: 4 };
    expect(eventLine({ dice_rolled: hit }, { ...told, faces_hidden: true })).toBe("Vex, Hit Roll.");
  });

  it("tells the game's course", () => {
    expect(line({ round_started: { round: 2 } })).toBe("Round 2 begins.");
    expect(line({ phase_started: { round: 2, phase: "assault" } })).toBe("Assault Phase begins.");
    expect(line({ game_ended: { winner: 1, reason: "final_score" } as never })).toBe(
      "Vex wins the game.",
    );
    expect(line({ game_ended: { winner: null, reason: "final_score" } as never })).toBe(
      "The game is a draw.",
    );
  });

  it("says nothing of the rest", () => {
    expect(line({ decision_resolved: {} })).toBeNull();
  });

  it("keeps the newest lines up to the limit", () => {
    const passes: Event[] = Array.from({ length: event_lines_max + 3 }, () => ({
      player_passed: { player: 0 },
    }));
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const kept = linesWith([], [...passes, { round_started: { round: 3 } }], told);
    linesWith(kept, passes, told);
    expect(warn).toHaveBeenCalledTimes(1);
    warn.mockRestore();
    expect(kept).toHaveLength(event_lines_max);
    expect(kept.at(-1)).toBe("Round 3 begins.");
  });
});
