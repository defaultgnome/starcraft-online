import { describe, expect, it } from "vitest";
import type { ContentData } from "../../gen/data";
import type { GameView } from "../../gen/engine";
import { dueOf } from "./ability-info";

const cost = (cost: unknown) => ({ id: "x", name: "X", cost, options: [] });
const content = {
  faction_cards: [{ id: "raynors_raiders", faction: "terran", resource: 2, abilities: [] }],
  tactical_cards: [
    { id: "barracks", faction: "terran", resource: 1, abilities: [cost({ amount: 3 })] },
    { id: "factory", faction: "terran", resource: 1, abilities: [cost({ variable: {} })] },
  ],
  creep_cards: [],
  units: [],
} as unknown as ContentData;
const view = {
  units: [],
  players: [
    {
      cards: [
        { card: { faction: "raynors_raiders" } },
        { card: { tactical: "barracks" } },
        { card: { tactical: "factory" } },
      ],
    },
  ],
} as unknown as GameView;
const draft = (card: number, ability: string, payment: number[]) => ({
  owner: { card },
  ability: ability as never,
  payment,
});

describe("dueOf", () => {
  it("owes the printed cost, less the cards named", () => {
    expect(dueOf(content, view, 0, draft(1, "x", []))).toBe("3 CP");
    expect(dueOf(content, view, 0, draft(1, "x", [0]))).toBe("1 CP");
    expect(dueOf(content, view, 0, draft(1, "x", [0, 2]))).toBeNull();
  });
  it("takes 1 off for each discount named", () => {
    const named = { ...draft(1, "x", []), discounts: [{ card: 2 }] };
    expect(dueOf(content, view, 0, named)).toBe("2 CP");
    expect(dueOf(content, view, 0, { ...named, payment: [0] })).toBeNull();
  });
  it("owes an X nothing once a discount is named", () => {
    const named = { ...draft(2, "x", []), discounts: [{ card: 1 }] };
    expect(dueOf(content, view, 0, named)).toBeNull();
  });
  it("owes an X until a card is named", () => {
    expect(dueOf(content, view, 0, draft(2, "x", []))).toBe("X CP");
    expect(dueOf(content, view, 0, draft(2, "x", [0]))).toBeNull();
  });
});
