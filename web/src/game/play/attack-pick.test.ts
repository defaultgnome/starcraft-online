import { createRoot, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { GameView } from "../../gen/engine";
import { createAttackPick } from "./attack-pick";

const content = {
  units: [
    {
      id: "marine",
      name: "Marine",
      weapons: [
        { id: "rifle", name: "Gauss Rifle", phase: "assault" },
        { id: "nades", name: "Grenades", phase: "assault" },
      ],
      upgrades: [],
    },
  ],
} as unknown as ContentData;
const view = { units: [{ id: 1, owner: 0, profile: "marine" }] } as unknown as GameView;

describe("createAttackPick", () => {
  it("stages a target with the first weapon when the Unit has several", () => {
    const stage = vi.fn();
    const engine = {
      unitWeapons: () => ({
        ok: [
          { weapon: "rifle", upgrade: null, models: 2 },
          { weapon: "nades", upgrade: null, models: 2 },
        ],
      }),
      validTargets: () => ({ ok: [{ unit: 8, dice: 6, spotter: null, uses: null }] }),
    } as unknown as Engine;
    createRoot((dispose) => {
      const pick = createAttackPick({
        view: () => view,
        engine: () => engine,
        content: () => content,
        stage,
      });
      pick.start(1, "ranged_attack");
      flush();
      expect(pick.menu()?.rows[0]?.map((entry) => entry.selected)).toEqual([true, false]);
      pick.tap(8);
      expect(stage).toHaveBeenLastCalledWith(expect.objectContaining({ weapon: 0, target: 8 }));
      dispose();
    });
  });
});
