import { createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { ContentData } from "../../gen/data";
import type { Command, Decision, GameView } from "../../gen/engine";
import { toasts } from "../../ui/toast";
import type { Engine } from "../../engine/engine";
import type { BoardModel } from "../board/board-state";
import { createPlay } from "./play-state";
import {
  activation,
  choice,
  displacement,
  draftPick,
  reactionWindow,
  unitTurn,
} from "./test-decisions";

const viewOf = (...decisions: Decision[]) => ({ decisions, units: [] }) as unknown as GameView;
const content = {
  units: [],
  deployment_cards: [{ id: "breach" }, { id: "acropolis" }],
} as unknown as ContentData;

const option = (at: number) => ({ kind: "option", option: at }) as const;
const pass = { kind: "pass" } as const;

interface Wired {
  engine?: Engine;
  open?: () => boolean;
  over?: () => boolean;
  onSelect?: (unit: number) => void;
}

function setup(first: GameView, seat: number | null = 0, wired: Wired = {}) {
  const state = { connected: true, open: true, selected: null as number | null };
  const board = {
    selected: () => state.selected,
    select: vi.fn(),
    setReach: vi.fn(),
    showDraft: vi.fn(),
    setPlaced: vi.fn(),
    setFollowerAim: vi.fn(),
    setArriving: vi.fn(),
    setDeployReach: vi.fn(),
    unitOf: (id: number) => first.units.find((unit) => unit.id === id),
    setDraft: vi.fn(),
    setDeployPick: vi.fn(),
    setMarked: vi.fn(),
    setBlast: vi.fn(),
    setSpot: vi.fn(),
    setGhosts: vi.fn(),
    setPointAim: vi.fn(),
    setAble: vi.fn(),
    setCasualties: vi.fn(),
    setReadout: vi.fn(),
  };
  const sent: Command[] = [];
  const made = createRoot((dispose) => {
    const [view, setView] = createSignal(first);
    const play = createPlay({
      view,
      seat: () => seat,
      engine: () => wired.engine ?? null,
      content: () => content,
      open: wired.open ?? (() => state.open),
      over: wired.over,
      onSelect: wired.onSelect,
      send: (command) => (state.connected ? sent.push(command) : null),
      board: board as unknown as BoardModel,
    });
    return { play, setView, dispose };
  });
  flush();
  const show = (view: GameView) => {
    made.setView(view);
    flush();
  };
  const act = (run: () => void) => {
    run();
    flush();
  };
  return { ...made, board, sent, state, show, act };
}

describe("createPlay", () => {
  it("says which Unit the player picked, own or enemy, and nothing for a deselect", () => {
    const picked: number[] = [];
    const onSelect = (unit: number) => void picked.push(unit);
    const { play, act, state, dispose } = setup(viewOf(), 0, { onSelect });
    act(() => play.select(4));
    act(() => play.tap(9, { x: 0, y: 0 }));
    state.selected = 9;
    act(() => play.tap(null, { x: 0, y: 0 }));
    expect(picked).toEqual([4, 9]);
    dispose();
  });

  it("stages your Choice's default and sends it only on Confirm", () => {
    const { play, sent, act, dispose } = setup(viewOf(choice("first_activation", 1)));
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    expect(sent).toEqual([]);
    act(play.confirm);
    expect(sent).toEqual([{ choose: { option: 1 } }]);
    expect(play.pending()).toBe(true);
    dispose();
  });

  it("refuses a second Confirm while one is in flight", () => {
    const { play, sent, dispose } = setup(viewOf(choice("first_activation")));
    play.confirm();
    play.confirm();
    flush();
    expect(sent).toHaveLength(1);
    expect(play.confirmable()).toBe(false);
    dispose();
  });

  it("keeps the pick and the flight when the same view is published again", () => {
    const view = viewOf(choice("first_activation"));
    const sent: Command[] = [];
    const { play, publish, dispose } = createRoot((dispose) => {
      const [held, publish] = createSignal({ view });
      const play = createPlay({
        view: () => held().view,
        seat: () => 0,
        engine: () => null,
        content: () => content,
        open: () => true,
        send: (command) => sent.push(command),
        board: {
          selected: () => null,
          setReach: vi.fn(),
          showDraft: vi.fn(),
          setPlaced: vi.fn(),
          setFollowerAim: vi.fn(),
          setArriving: vi.fn(),
          setDeployReach: vi.fn(),
          unitOf: () => undefined,
          setDraft: vi.fn(),
          setDeployPick: vi.fn(),
          setMarked: vi.fn(),
          setBlast: vi.fn(),
          setSpot: vi.fn(),
          setGhosts: vi.fn(),
          setPointAim: vi.fn(),
          setAble: vi.fn(),
          setCasualties: vi.fn(),
          setReadout: vi.fn(),
        } as unknown as BoardModel,
      });
      return { play, publish, dispose };
    });
    flush();
    play.stage({ kind: "choose", option: 1 });
    flush();
    play.confirm();
    flush();
    publish({ view });
    flush();
    play.confirm();
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    expect(play.pending()).toBe(true);
    expect(sent).toHaveLength(1);
    dispose();
  });

  it("clears pending on its own ack, and only its own", () => {
    const { play, act, dispose } = setup(viewOf(choice("first_activation")));
    act(play.confirm);
    act(() => play.received([], 9));
    expect(play.pending()).toBe(true);
    act(() => play.received([], 1));
    expect(play.pending()).toBe(false);
    dispose();
  });

  it("keeps the Staged Action after a refusal", () => {
    const { play, act, dispose } = setup(viewOf(draftPick("pick_mission", [0, 1])));
    act(() => play.stage({ kind: "draft_pick", option: 1 }));
    act(play.confirm);
    act(() => play.rejected(1, { room: "not_allowed" }));
    expect(play.pending()).toBe(false);
    expect(play.staged()).toEqual({ kind: "draft_pick", option: 1 });
    dispose();
  });

  it("restages the default of a new view, and forgets what was staged and in flight", () => {
    const { play, board, show, act, dispose } = setup(viewOf(draftPick("pick_mission", [0, 1])));
    act(() => play.stage({ kind: "draft_pick", option: 1 }));
    act(play.confirm);
    show(viewOf(choice("first_activation", 1)));
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    expect(play.pending()).toBe(false);
    expect(board.setReach).toHaveBeenLastCalledWith(null);
    expect(board.setDraft).toHaveBeenLastCalledWith(null);
    show(viewOf(activation()));
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("drops a hovered draft option when the decision changes", () => {
    const { play, board, show, act, dispose } = setup(viewOf(draftPick("pick_deployment", [0, 1])));
    act(() => play.hover(1));
    expect(board.showDraft).toHaveBeenLastCalledWith(expect.any(String));
    show(viewOf(draftPick("pick_deployment", [0, 1])));
    expect(board.showDraft).toHaveBeenLastCalledWith(null);
    dispose();
  });

  it("keeps the Staged Action while the same view is published again", () => {
    const view = viewOf(choice("first_activation"));
    const { play, show, act, dispose } = setup(view);
    act(() => play.stage({ kind: "choose", option: 1 }));
    show(view);
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    dispose();
  });

  it("stages a pass without sending it, where there is one", () => {
    const { play, sent, show, act, dispose } = setup(viewOf(activation()));
    act(play.pass);
    expect(play.staged()).toEqual({ kind: "pass" });
    expect(sent).toEqual([]);
    show(viewOf(choice("first_activation")));
    act(play.pass);
    expect(play.staged()).toEqual({ kind: "choose", option: 0 });
    dispose();
  });

  it("steps back from a staged option to the default", () => {
    const { play, act, dispose } = setup(viewOf(choice("first_activation")));
    act(() => play.stage({ kind: "choose", option: 1 }));
    act(play.back);
    expect(play.staged()).toEqual({ kind: "choose", option: 0 });
    dispose();
  });

  it("drops the staged pick on cancel", () => {
    const { play, act, dispose } = setup(viewOf(choice("first_activation")));
    act(() => play.stage({ kind: "choose", option: 1 }));
    act(play.cancelStaged);
    expect(play.staged()).toEqual({ kind: "choose", option: 0 });
    dispose();
  });

  it("steps back from a staged pass to nothing under an activation", () => {
    const { play, act, dispose } = setup(viewOf(activation()));
    act(play.pass);
    act(play.back);
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("deselects the Unit on back when nothing is staged or armed", () => {
    const { play, board, state, act, dispose } = setup(viewOf(activation()));
    state.selected = 3;
    act(play.back);
    expect(board.select).toHaveBeenCalledWith(null);
    dispose();
  });

  it("does nothing on back while a command is in flight", () => {
    const { play, board, state, act, dispose } = setup(viewOf(choice("first_activation")));
    act(() => play.stage({ kind: "choose", option: 1 }));
    act(play.confirm);
    state.selected = 3;
    act(play.back);
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    expect(board.select).not.toHaveBeenCalled();
    dispose();
  });

  it("stages an option on the first fire and sends it on the second", () => {
    const { play, sent, act, dispose } = setup(viewOf(choice("first_activation", 0)));
    act(() => play.fire(option(1)));
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    expect(play.ready(option(1))).toBe(true);
    expect(sent).toEqual([]);
    act(() => play.fire(option(1)));
    expect(sent).toEqual([{ choose: { option: 1 } }]);
    dispose();
  });

  it("stages a draft pick as a draft pick", () => {
    const { play, act, dispose } = setup(viewOf(draftPick("pick_mission", [3, 4])));
    act(() => play.fire(option(1)));
    expect(play.staged()).toEqual({ kind: "draft_pick", option: 1 });
    dispose();
  });

  it("sends a Choice's default on one fire of it", () => {
    const { play, sent, act, dispose } = setup(viewOf(choice("first_activation", 1)));
    act(() => play.fire(option(1)));
    expect(sent).toEqual([{ choose: { option: 1 } }]);
    dispose();
  });

  it("arms the pass on the first fire and sends it on the second", () => {
    const { play, sent, act, dispose } = setup(viewOf(activation()));
    act(() => play.fire(pass));
    expect(play.armed(pass)).toBe(true);
    expect(sent).toEqual([]);
    act(() => play.fire(pass));
    expect(sent).toEqual([{ pass: {} }]);
    dispose();
  });

  it("declines a reaction window in one fire of the pass, Decline being staged", () => {
    const { play, sent, act, dispose } = setup(viewOf(reactionWindow()));
    act(() => play.fire(pass));
    expect(sent).toEqual([{ decline_reaction: {} }]);
    dispose();
  });

  it("sends a staged reaction on confirm, as Enter does", () => {
    const { play, sent, act, dispose } = setup(viewOf(reactionWindow()));
    const react = {
      kind: "react",
      unit: 1,
      ability: "orders",
      targets: [],
      payment: [],
      discounts: [],
    };
    act(() => play.stage(react as never));
    expect(play.confirmable()).toBe(true);
    act(play.confirm);
    expect(sent).toEqual([
      { react: { unit: 1, ability: "orders", targets: [], payment: [], discounts: [] } },
    ]);
    dispose();
  });

  it("fires the selected Decline entry of a reaction window", () => {
    const { play, sent, act, dispose } = setup(viewOf(reactionWindow()));
    const decline = { label: "Decline", selected: true, choose: vi.fn() };
    act(() => play.fire({ kind: "entry", entry: decline }));
    expect(decline.choose).not.toHaveBeenCalled();
    expect(sent).toEqual([{ decline_reaction: {} }]);
    dispose();
  });

  it("unpicks a selected casualty on fire rather than sending", () => {
    const { play, sent, act, dispose } = setup(viewOf(reactionWindow()));
    const entry = { label: "Model 1", selected: true, fires: false as const, choose: vi.fn() };
    act(() => play.fire({ kind: "entry", entry }));
    expect(entry.choose).toHaveBeenCalledOnce();
    expect(sent).toEqual([]);
    dispose();
  });

  it("does nothing on a fire of the staged option while the game is not open", () => {
    const { play, sent, state, act, dispose } = setup(viewOf(choice("first_activation", 0)));
    state.open = false;
    act(() => play.fire(option(0)));
    expect(sent).toEqual([]);
    dispose();
  });

  it("fires nothing while a command is in flight, nor for a spectator or the opponent", () => {
    const flying = setup(viewOf(choice("first_activation", 0)));
    flying.act(() => flying.play.fire(option(0)));
    flying.act(() => flying.play.fire(option(1)));
    expect(flying.sent).toHaveLength(1);
    expect(flying.play.staged()).toEqual({ kind: "choose", option: 0 });
    flying.dispose();
    for (const seat of [null, 1]) {
      const { play, sent, act, dispose } = setup(viewOf(choice("first_activation", 0)), seat);
      act(() => play.fire(option(0)));
      act(() => play.fire(option(0)));
      expect(sent).toEqual([]);
      dispose();
    }
  });

  it("gives a spectator and the opponent nothing to stage", () => {
    for (const seat of [null, 1]) {
      const { play, sent, act, dispose } = setup(viewOf(reactionWindow(0)), seat);
      expect(play.yours()).toBe(false);
      expect(play.staged()).toBeNull();
      act(play.pass);
      act(play.confirm);
      expect(play.staged()).toBeNull();
      expect(sent).toEqual([]);
      dispose();
    }
  });

  it("drops a half-made pick when the game ends", () => {
    const [over, setOver] = createSignal(false);
    const view = viewOf(choice("colour", 1));
    const { play, act, dispose } = setup(view, 0, { over });
    act(() => play.fire(option(0)));
    act(() => setOver(true));
    expect(play.yours()).toBe(false);
    expect(play.staged()).toBeNull();
    act(() => play.fire(option(0)));
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("sends nothing while the game is not open", () => {
    const { play, sent, state, act, dispose } = setup(viewOf(choice("first_activation")));
    state.open = false;
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });

  it("says so and keeps the Staged Action when nothing went", () => {
    const { play, state, act, dispose } = setup(viewOf(choice("first_activation")));
    state.connected = false;
    act(play.confirm);
    expect(play.pending()).toBe(false);
    expect(play.staged()).toEqual({ kind: "choose", option: 0 });
    expect(toasts().at(-1)?.message).toBe("Not connected. Try again in a moment.");
    dispose();
  });

  it("clears pending when the room could not take the command at all", () => {
    const { play, act, dispose } = setup(viewOf(choice("first_activation")));
    act(play.confirm);
    act(() => play.rejected(0, { room: "unavailable" }));
    expect(play.pending()).toBe(false);
    dispose();
  });

  it("keeps the command in flight when saving or playing on is refused", () => {
    const { play, act, dispose } = setup(viewOf(choice("first_activation")));
    act(play.confirm);
    act(() => play.rejected(0, { room: "not_allowed" }));
    expect(play.pending()).toBe(true);
    dispose();
  });

  it("selects the Unit under a tap", () => {
    const { play, board, dispose } = setup(viewOf(activation()));
    play.tap(3, { x: 0, y: 0 });
    expect(board.select).toHaveBeenCalledWith(3);
    dispose();
  });
});

describe("a pushed-aside token", () => {
  const view = (player = 0) =>
    ({
      decisions: [displacement(player)],
      map: { width: 5400, height: 3600 },
      tokens: [
        {
          id: 9,
          circle: {
            centre: { x: 1500, y: 1000 },
            radius: 100,
            half_spine: 0,
            facing: 0,
            cross: false,
          },
        },
      ],
      units: [
        {
          id: 1,
          models: [{ position: { x: 1550, y: 1000 }, base: { circle: { radius: 63 } }, facing: 0 }],
        },
      ],
    }) as unknown as GameView;

  it("stages the spot in contact with the Leading Model, in the direction tapped", () => {
    const { play, board, act, dispose } = setup(view());
    act(() => play.tap(null, { x: 1550, y: 1500 }));
    expect(play.staged()).toEqual({ kind: "displace", at: { x: 1550, y: 1164 } });
    expect(board.setSpot).toHaveBeenLastCalledWith({
      at: { x: 1550, y: 1164 },
      base: { circle: { radius: 100 } },
      facing: 0,
    });
    act(play.confirm);
    expect(play.pending()).toBe(true);
    dispose();
  });

  it("rounds the diagonal as the engine does: a tap just off the centre stays in contact", () => {
    const { play, act, dispose } = setup(view());
    act(() => play.tap(null, { x: 1560, y: 1010 }));
    // 164 along (10, 10): the length in sixteenths is floored, then each side rounds.
    expect(play.staged()).toEqual({ kind: "displace", at: { x: 1666, y: 1116 } });
    dispose();
  });

  it("ignores a tap of the player who does not answer, and clears the ghost on a new view", () => {
    const other = setup(view(1));
    other.act(() => other.play.tap(null, { x: 1550, y: 1500 }));
    expect(other.play.staged()).toBeNull();
    other.dispose();
    const { play, board, show, act, dispose } = setup(view());
    act(() => play.tap(null, { x: 1550, y: 1500 }));
    show(view());
    expect(play.staged()).toBeNull();
    expect(board.setSpot).toHaveBeenLastCalledWith(null);
    dispose();
  });
});

describe("a Unit Turn with nothing left to do", () => {
  const listing = (actions: string[], abilities: string[]) =>
    ({
      legalActions: () => ({ ok: actions }),
      usableAbilities: () => ({ ok: abilities.map((ability) => ({ ability })) }),
    }) as unknown as Engine;
  const idle = listing([], []);
  const end = { end_activation: {} };

  it("ends the Activation by itself, once", () => {
    const { sent, show, dispose } = setup(viewOf(activation()), 0, { engine: idle });
    expect(sent).toEqual([]);
    const view = viewOf(unitTurn());
    show(view);
    expect(sent).toEqual([end]);
    show(view);
    expect(sent).toEqual([end]);
    dispose();
  });

  it("waits while an ability or an Action is left", () => {
    for (const engine of [listing([], ["pylon_warp_in"]), listing(["ranged_attack"], [])]) {
      const { sent, dispose } = setup(viewOf(unitTurn()), 0, { engine });
      expect(sent).toEqual([]);
      dispose();
    }
  });

  it("passes nothing for the opponent, a spectator or an engine that cannot say", () => {
    const refused = { legalActions: () => ({ error: "no" }), usableAbilities: () => ({ ok: [] }) };
    const cases: [number | null, Engine | undefined][] = [
      [1, idle],
      [null, idle],
      [0, undefined],
      [0, refused as unknown as Engine],
    ];
    for (const [seat, engine] of cases) {
      const { sent, dispose } = setup(viewOf(unitTurn()), seat, { engine });
      expect(sent).toEqual([]);
      dispose();
    }
  });

  it("holds through the score review, and ends the Activation once it closes", () => {
    const [open, setOpen] = createSignal(false);
    const { sent, act, dispose } = setup(viewOf(unitTurn()), 0, { engine: idle, open });
    expect(sent).toEqual([]);
    act(() => setOpen(true));
    expect(sent).toEqual([end]);
    dispose();
  });
});
