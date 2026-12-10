import { createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { ContentData } from "../../gen/data";
import type { Command, Decision, GameView } from "../../gen/engine";
import { toasts } from "../../ui/toast";
import type { BoardModel } from "../board/board-state";
import { createPlay } from "./play-state";
import { activation, choice, displacement, draftPick, reactionWindow } from "./test-decisions";

const viewOf = (...decisions: Decision[]) => ({ decisions, units: [] }) as unknown as GameView;
const content = { units: [] } as unknown as ContentData;

function setup(first: GameView, seat: number | null = 0) {
  const board = {
    selected: () => null,
    select: vi.fn(),
    setReach: vi.fn(),
    setPlaced: vi.fn(),
    setDraft: vi.fn(),
    setDeployPick: vi.fn(),
    setMarked: vi.fn(),
    setBlast: vi.fn(),
    setSpot: vi.fn(),
    setGhosts: vi.fn(),
  };
  const sent: Command[] = [];
  const state = { connected: true, open: true };
  const made = createRoot((dispose) => {
    const [view, setView] = createSignal(first);
    const play = createPlay({
      view,
      seat: () => seat,
      engine: () => null,
      content: () => content,
      open: () => state.open,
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
  it("stages your Choice's default and sends it only on Confirm", () => {
    const { play, sent, act, dispose } = setup(viewOf(choice("colour", 1)));
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    expect(sent).toEqual([]);
    act(play.confirm);
    expect(sent).toEqual([{ choose: { option: 1 } }]);
    expect(play.pending()).toBe(true);
    dispose();
  });

  it("refuses a second Confirm while one is in flight", () => {
    const { play, sent, dispose } = setup(viewOf(choice("colour")));
    play.confirm();
    play.confirm();
    flush();
    expect(sent).toHaveLength(1);
    expect(play.confirmable()).toBe(false);
    dispose();
  });

  it("keeps the pick and the flight when the same view is published again", () => {
    const view = viewOf(choice("colour"));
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
          setPlaced: vi.fn(),
          setDraft: vi.fn(),
          setDeployPick: vi.fn(),
          setMarked: vi.fn(),
          setBlast: vi.fn(),
          setSpot: vi.fn(),
          setGhosts: vi.fn(),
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
    const { play, act, dispose } = setup(viewOf(choice("colour")));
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
    show(viewOf(choice("first_player_marker", 1)));
    expect(play.staged()).toEqual({ kind: "choose", option: 1 });
    expect(play.pending()).toBe(false);
    expect(board.setReach).toHaveBeenLastCalledWith(null);
    expect(board.setDraft).toHaveBeenLastCalledWith(null);
    show(viewOf(activation()));
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("keeps the Staged Action while the same view is published again", () => {
    const view = viewOf(choice("colour"));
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
    show(viewOf(choice("colour")));
    act(play.pass);
    expect(play.staged()).toEqual({ kind: "choose", option: 0 });
    dispose();
  });

  it("goes back to the default on Cancel", () => {
    const { play, show, act, dispose } = setup(viewOf(choice("colour")));
    act(() => play.stage({ kind: "choose", option: 1 }));
    act(play.cancel);
    expect(play.staged()).toEqual({ kind: "choose", option: 0 });
    show(viewOf(activation()));
    act(play.pass);
    act(play.cancel);
    expect(play.staged()).toBeNull();
    dispose();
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

  it("sends nothing while the game is not open", () => {
    const { play, sent, state, act, dispose } = setup(viewOf(choice("colour")));
    state.open = false;
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });

  it("says so and keeps the Staged Action when nothing went", () => {
    const { play, state, act, dispose } = setup(viewOf(choice("colour")));
    state.connected = false;
    act(play.confirm);
    expect(play.pending()).toBe(false);
    expect(play.staged()).toEqual({ kind: "choose", option: 0 });
    expect(toasts().at(-1)?.message).toBe("Not connected. Try again in a moment.");
    dispose();
  });

  it("clears pending when the room could not take the command at all", () => {
    const { play, act, dispose } = setup(viewOf(choice("colour")));
    act(play.confirm);
    act(() => play.rejected(0, { room: "unavailable" }));
    expect(play.pending()).toBe(false);
    dispose();
  });

  it("keeps the command in flight when saving or playing on is refused", () => {
    const { play, act, dispose } = setup(viewOf(choice("colour")));
    act(play.confirm);
    act(() => play.rejected(0, { room: "offer_withdrawn" }));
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
