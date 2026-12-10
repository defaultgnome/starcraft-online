// The ability flows through the play controller: from the action bar, a Reaction, an input.
import { createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { Command, Decision, GameView, Unit } from "../../gen/engine";
import type { BoardModel } from "../board/board-state";
import { createPlay } from "./play-state";
import { activation } from "./test-decisions";

const text = (id: string, cost: unknown = null, options: string[] = []) => ({
  id,
  name: id,
  text: "words",
  cost,
  options,
});
const orders_options = ["Critical Hit (2)", "Ignore Disengage", "Remove Activation Marker"];
const content = {
  units: [
    {
      id: "marine",
      name: "Marine",
      abilities: [text("orders", { amount: 1 }, orders_options), text("consume")],
      upgrades: [],
    },
  ],
  faction_cards: [
    { id: "khalai", name: "Khalai", resource: 2, abilities: [text("daeuhl")] },
    { id: "daelaam", name: "Daelaam", resource: 1, abilities: [text("ancestral_wisdom")] },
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
    units: [unitAt(1, 0, 100), unitAt(2, 1, 500), { ...unitAt(3, 0, 0), models: [] }],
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

// What the engine lists: who may discount and pay, the options, and the Units a Trigger names.
const orders = { owner: { unit: 1 }, ability: "orders", discounts: [1], option_count: 3 };
const daeuhl = { owner: { card: 0 }, ability: "daeuhl", discounts: [], option_count: 1 };
const engine = {
  legalActions: () => ({ ok: [] }),
  usableAbilities: () => ({ ok: [{ ...orders, payers: [0, 1], named: [] }] }),
  eligibleReactions: () => ({ ok: [{ ...daeuhl, payers: [1], named: [2, 1] }] }),
} as unknown as Engine;

function setup(decision: Decision) {
  const [selected, select] = createSignal<number | null>(null, { ownedWrite: true });
  const board = {
    selected,
    select,
    observer: () => null,
    setReach: vi.fn(),
    showDraft: vi.fn(),
    setPlaced: vi.fn(),
    setDraft: vi.fn(),
    preview: vi.fn(() => ({ kind: "waiting" })),
    setDeployPick: vi.fn(),
    setMarked: vi.fn(),
    setAble: vi.fn(),
    setReadout: vi.fn(),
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
  return { ...made, sent, act, choose, board };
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
    choose("Ignore Disengage");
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
      discounts: [],
    });
    choose("Decline");
    expect(play.staged()).toEqual({ kind: "pass" });
    expect(play.ability()).toBeNull();
    act(play.confirm);
    expect(sent).toEqual([{ decline_reaction: {} }]);
    dispose();
  });

  it("previews no path for an input that names where a Unit is set", () => {
    const input = {
      ability_input: { player: 0, owner: { unit: 1 }, ability: "orders", kind: "path" },
    } as unknown as Decision;
    const { play, act, board, dispose } = setup(input);
    act(() => play.tap(null, { x: 300, y: 500 }));
    expect(board.setDraft).toHaveBeenLastCalledWith(null);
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

describe("aiming an ability", () => {
  const aimed = () => {
    const made = setup(activation());
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("orders");
    return made;
  };
  const labels = (made: ReturnType<typeof aimed>) =>
    made.play
      .menu()
      ?.rows.flat()
      .map((entry) => entry.label) ?? [];

  it("names a whole table edge", () => {
    const made = aimed();
    made.choose("Edge");
    made.choose("Left edge");
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({
      use_ability: { targets: [{ edge: { side: "left", from: 0, to: 2000 } }] },
    });
    made.dispose();
  });

  it.each(["Marker", "Card", "Edge"])("adds no Unit on a board tap while aiming at %s", (aim) => {
    const made = aimed();
    made.choose(aim);
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    expect(labels(made).filter((label) => label.endsWith("(remove)"))).toEqual([]);
    made.dispose();
  });

  it("drags the Leading Model only while aiming a move, then draws and names it", () => {
    const made = aimed();
    const own = { id: 1 } as unknown as Unit;
    expect(made.play.draggable(own)).toBe(false);
    made.choose("Move to");
    expect(made.play.draggable(own)).toBe(true);
    const to = { x: 300, y: 500 };
    made.act(() => made.play.drag({ phase: "end", unit: 1, leading_model: 0, to }));
    expect(made.board.setDraft).toHaveBeenLastCalledWith(
      expect.objectContaining({ unit: 1, leader: 0, to, ability: "orders" }),
    );
    expect(labels(made)).toContain('Move to 3.00", 5.00" (remove)');
    made.choose('Move to 3.00", 5.00" (remove)');
    expect(made.board.setDraft).toHaveBeenLastCalledWith(null);
    made.dispose();
  });

  describe("the verdict on a path", () => {
    const answered = (problem: string | null, lost: number[] = []) => ({
      kind: "ok",
      value: {
        move: { unit: 1, leader: 0, to: { x: 300, y: 500 } },
        check: { problem, path: [], length: 0 },
        lost,
      },
    });
    const dragged = (answer: unknown) => {
      const made = aimed();
      made.act(() => made.play.tap(2, { x: 500, y: 100 }));
      made.choose("Move to");
      // Before the drag: the preview is a memo, and this stand-in for the board's is not reactive.
      made.board.preview.mockReturnValue(answer as never);
      made.act(() =>
        made.play.drag({ phase: "end", unit: 1, leading_model: 0, to: { x: 300, y: 500 } }),
      );
      return made;
    };

    it("keeps the Models the path would remove", () => {
      const made = dragged(answered(null, [1]));
      expect(made.play.preview()).toMatchObject({ lost: [1], mover: 1, ready: true });
      made.dispose();
    });

    it("blocks Confirm on what the ability does not allow, in its own words", () => {
      const made = dragged(answered("too_far"));
      expect(made.play.preview()).toMatchObject({
        ready: false,
        lines: ["That is further than the ability allows."],
      });
      made.dispose();
    });

    it("leaves a path only Confirm can judge sendable", () => {
      const made = dragged(answered("not_previewed"));
      expect(made.play.preview()).toMatchObject({
        ready: true,
        lines: ["Checked when you Confirm."],
      });
      made.dispose();
    });
  });

  it("previews no move for a Unit in Reserves, but names its destination", () => {
    const made = aimed();
    made.act(() => made.play.select(3));
    made.choose("Move to");
    const to = { x: 300, y: 500 };
    const check = { problem: "in_reserves", path: [], length: 0 };
    const answer = { kind: "ok", value: { move: { unit: 3, leader: 0, to }, check, lost: [] } };
    made.board.preview.mockReturnValue(answer as never);
    made.act(() => made.play.drag({ phase: "end", unit: 1, leading_model: 0, to }));
    expect(labels(made)).toContain('Move to 3.00", 5.00" (remove)');
    expect(made.board.setDraft).toHaveBeenLastCalledWith(
      expect.objectContaining({ kind: "move", unit: 3, to, ability: "orders" }),
    );
    // The engine has nothing on the board to judge: no words, and Confirm decides.
    expect(made.play.preview()).toMatchObject({ lines: [], ready: true, lost: [] });
    made.dispose();
  });

  it("says where a targeted point is", () => {
    const made = aimed();
    made.choose("Point");
    made.act(() => made.play.tap(null, { x: 300, y: 500 }));
    expect(labels(made)).toContain('Point 3.00", 5.00" (remove)');
    made.dispose();
  });

  it("offers the cards that discount, and sends the one named", () => {
    const made = aimed();
    made.choose("Discount: Daelaam");
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({ use_ability: { discounts: [{ card: 1 }] } });
    made.dispose();
  });

  it("names the Model a Consume removes", () => {
    const made = aimed();
    made.choose("Consume");
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({
      use_ability: { targets: [], discounts: [{ consume: { unit: 1, model: 0 } }] },
    });
    made.dispose();
  });
});
