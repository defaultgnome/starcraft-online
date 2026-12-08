// The ability flows through the play controller: from the action bar, a Reaction, an input.
import { createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { Command, Decision, GameView } from "../../gen/engine";
import type { BoardModel } from "../board/board-state";
import { createPlay } from "./play-state";
import { activation } from "./test-decisions";

const text = (id: string, cost: unknown = null) => ({ id, name: id, text: "words", cost });
const content = {
  units: [{ id: "marine", name: "Marine", abilities: [text("orders")], upgrades: [] }],
  faction_cards: [
    { id: "khalai", name: "Khalai", resource: 2, abilities: [text("daeuhl")] },
    { id: "daelaam", name: "Daelaam", resource: 1, abilities: [] },
  ],
  tactical_cards: [],
  creep_cards: [],
} as unknown as ContentData;

const unitAt = (id: number, owner: number, x: number) => ({
  id,
  owner,
  profile: "marine",
  activated_in: null,
  models: [{ position: { x, y: 100 }, base: { circle: { radius: 40 } } }],
});

const viewOf = (decision: Decision) =>
  ({
    decisions: [decision],
    units: [unitAt(1, 0, 100), unitAt(2, 1, 500)],
    players: [
      {
        cards: [
          { card: { faction: "khalai" }, exhausted: false },
          { card: { faction: "daelaam" }, exhausted: false },
        ],
      },
    ],
    map: { width: 2000, height: 2000 },
    markers: [],
    phase: "movement",
  }) as unknown as GameView;

const engine = {
  legalActions: () => ({ ok: [] }),
  usableAbilities: () => ({ ok: [{ owner: { unit: 1 }, ability: "orders" }] }),
  eligibleReactions: () => ({ ok: [{ owner: { card: 0 }, ability: "daeuhl" }] }),
} as unknown as Engine;

function setup(decision: Decision) {
  const [selected, select] = createSignal<number | null>(null, { ownedWrite: true });
  const board = {
    selected,
    select,
    observer: () => null,
    setReach: vi.fn(),
    setDraft: vi.fn(),
    setDeployPick: vi.fn(),
    setMarked: vi.fn(),
  };
  const sent: Command[] = [];
  const made = createRoot((dispose) => {
    const [view] = createSignal(viewOf(decision));
    const play = createPlay({
      view,
      seat: () => 0,
      engine: () => engine,
      content: () => content,
      open: () => true,
      send: (command) => sent.push(command),
      board: board as unknown as BoardModel,
    });
    return { play, dispose };
  });
  flush();
  const act = (run: () => void) => {
    run();
    flush();
  };
  const choose = (label: string) => {
    const entry = made.play
      .menu()
      ?.rows.flat()
      .find((other) => other.label === label);
    if (entry === undefined) throw new Error(`No entry ${label}.`);
    act(entry.choose);
  };
  return { ...made, sent, act, choose };
}

describe("abilities in play", () => {
  it("lists the usable abilities from the action bar and sends the one aimed", () => {
    const { play, sent, act, choose, dispose } = setup(activation());
    act(() => play.tap(1, { x: 100, y: 100 }));
    expect(play.actions()).toEqual(["ability"]);
    act(() => play.chooseAction("ability"));
    choose("orders");
    expect(play.ability()).toEqual({ name: "orders", text: "words" });
    act(() => play.tap(2, { x: 500, y: 100 }));
    choose("Option 2");
    expect(sent).toEqual([]);
    act(play.confirm);
    expect(sent).toEqual([
      {
        use_ability: {
          unit: 1,
          owner: { unit: 1 },
          ability: "orders",
          targets: [{ unit: 2 }],
          payment: [],
          option: 1,
          path: null,
          discounts: [],
        },
      },
    ]);
    dispose();
  });

  it("stages Decline in a Reaction Window, and a Reaction only when chosen", () => {
    const trigger = { charge_declared: { unit: 2, targets: [1] } };
    const window = { reaction_window: { player: 0, trigger } } as unknown as Decision;
    const { play, sent, act, choose, dispose } = setup(window);
    expect(play.staged()).toEqual({ kind: "pass" });
    choose("daeuhl (Khalai)");
    expect(play.staged()).toEqual({
      kind: "react",
      unit: 1,
      ability: "daeuhl",
      targets: [],
      payment: [],
    });
    choose("Decline");
    expect(play.staged()).toEqual({ kind: "pass" });
    expect(play.ability()).toBeNull();
    act(play.confirm);
    expect(sent).toEqual([{ decline_reaction: {} }]);
    dispose();
  });

  it("opens the picker for an ability input, and Decline declines it", () => {
    const input = {
      ability_input: { player: 0, owner: { unit: 1 }, ability: "orders", kind: "targets" },
    } as unknown as Decision;
    const { play, sent, act, dispose } = setup(input);
    expect(play.ability()?.name).toBe("orders");
    expect(play.confirmable()).toBe(false);
    act(() => play.select(2));
    expect(play.confirmable()).toBe(true);
    act(play.pass);
    act(play.confirm);
    expect(sent).toEqual([{ ability_input: { targets: [], path: null, decline: true } }]);
    dispose();
  });
});
