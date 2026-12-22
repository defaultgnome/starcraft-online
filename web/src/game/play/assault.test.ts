import { createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { ActionKind, Command, Decision, GameView, Move } from "../../gen/engine";
import type { BoardModel } from "../board/board-state";
import { unitAt } from "../board/test-units";
import { toggleTool } from "../tools";
import { cardQuiet, rowClassOf } from "./PickMenu";
import { createPlay } from "./play-state";
import { activation } from "./test-decisions";

const hold = { kind: "action", action: "hold" } as const;

const mine = unitAt(
  1,
  [
    [500, 500],
    [700, 500],
  ],
  { profile: "marine" },
);
const foe = unitAt(
  8,
  [
    [1500, 500],
    [1500, 1500],
  ],
  { owner: 1, profile: "marauder" },
);
const other = unitAt(9, [[1500, 900]], { owner: 1, profile: "marauder" });
const viewOf = (decision: Decision) =>
  ({
    decisions: [decision],
    units: [mine, foe, other],
    map: { width: 4000, height: 3000 },
    markers: [
      { position: { x: 3000, y: 500 }, on_battlefield: true },
      { position: { x: 600, y: 500 }, on_battlefield: true },
      { position: { x: 500, y: 500 }, on_battlefield: false },
    ],
    deployment: "acropolis",
    charge: null,
    effect_options: [],
  }) as unknown as GameView;
const content = {
  units: [
    {
      id: "marine",
      name: "Marine",
      weapons: [
        { id: "rifle", name: "Gauss Rifle", phase: "assault" },
        { id: "bayonet", name: "Bayonet", phase: "combat" },
      ],
      upgrades: [
        { effects: [{ add_weapon: { id: "nades", name: "Grenades", phase: "assault" } }] },
      ],
    },
    { id: "marauder", name: "Marauders", weapons: [], upgrades: [] },
  ],
} as unknown as ContentData;

const slot = (weapon: string, models = 2) => ({ weapon, upgrade: null, models, usable: true });

/** What the engine answers wrongly, or refuses. */
interface Broken {
  targets?: string;
  problem?: string;
  /** The weapon has a Blast Template. */
  blast?: boolean;
  /** The game takes no commands, so nothing staged is sendable. */
  closed?: boolean;
  /** By Model of the charger, the die face each target needs, the chosen ones counted. */
  needs?: (chosen: number[]) => Record<number, (number | null)[]>;
  /** The Reactions the engine lists as eligible, of Unit 1. */
  reactions?: string[];
  /** The rules leave Model 0 no way out of the casualties. */
  forced?: boolean;
}

function setup(actions: ActionKind[], first: Decision = activation(), broken: Broken = {}) {
  const sent: Command[] = [];
  const engine = {
    // One of two Models dies; forced, Model 0 first and then Model 1 is offered.
    casualtyChoices: (_: GameView, picked: number[]) => {
      if (broken.forced) return { ok: { order: [0, ...picked.slice(1)], next: [1] } };
      return { ok: { order: picked, next: picked.length > 0 ? [] : [0, 1] } };
    },
    previewMove: () => ({ ok: { check: { problem: null }, snapped: null } }),
    followerReach: () => ({ failure: "no shading" }),
    legalActions: (_: GameView, unit: number) => ({ ok: unit === 1 ? actions : [] }),
    unitWeapons: () => ({ ok: [slot("rifle"), slot("bayonet"), slot("nades", 0)] }),
    validTargets: (_: GameView, _unit: number, weapon: number) =>
      broken.targets !== undefined
        ? { failure: broken.targets }
        : { ok: [{ unit: weapon ? 9 : 8, dice: weapon ? 4 : 6, spotter: null, uses: null }] },
    chargeOptions: (_: GameView, _unit: number, chosen: number[]) => {
      const needs = broken.needs?.(chosen) ?? { 8: [2, 2], 9: [4, 4] };
      return {
        ok: Object.entries(needs).map(([unit, faces]) => ({ unit: Number(unit), needs: faces })),
      };
    },

    eligibleReactions: () => ({
      ok: (broken.reactions ?? []).map((ability) => ({
        owner: { unit: 1 },
        ability,
        named: [],
      })),
    }),
    blastCover: () =>
      broken.blast
        ? {
            ok: {
              centre: { x: 0, y: 0 },
              radius: 250,
              units: [{ unit: 8, models: [0], spillover: false }],
            },
          }
        : { failure: "no template" },
  } as unknown as Engine;
  const made = createRoot((dispose) => {
    const [picked, setPicked] = createSignal<number | null>(null, { ownedWrite: true });
    const [aimed, setAimed] = createSignal<number | null>(null, { ownedWrite: true });
    const [draft, setDraft] = createSignal<Move | null>(null, { ownedWrite: true });
    const [view, setView] = createSignal(viewOf(first));
    const board = {
      // Only your own Unit is selectable; anything picked is still the observer.
      selected: () => (picked() === 1 ? 1 : null),
      select: vi.fn((unit: number | null) => {
        setPicked(unit);
        setAimed(null);
      }),
      observer: picked,
      sightTarget: aimed,
      setSightTarget: vi.fn((unit: number | null) => void setAimed(unit)),
      setReach: vi.fn(),
      showDraft: vi.fn(),
      setDeployPick: vi.fn(),
      setMarked: vi.fn(),
      setLeaderRing: vi.fn(),
      setBlast: vi.fn(),
      setSpot: vi.fn(),
      setGhosts: vi.fn(),
      setPointAim: vi.fn(),
      setAble: vi.fn(),
      setCasualties: vi.fn(),
      setReadout: vi.fn(),
      setPlaced: vi.fn(),
      setFollowerAim: vi.fn(),
      setArriving: vi.fn(),
      setDeployReach: vi.fn(),
      unitOf: (id: number) => view().units.find((unit) => unit.id === id),
      setDraft: vi.fn((move: Move | null) => void setDraft(move)),
      preview: () => {
        const move = draft();
        if (move === null) return { kind: "waiting" };
        const check = { problem: broken.problem ?? null, path: [], length: 540 };
        const rest = {
          followers: [],
          lost: [],
          manual: [],
          hand_problem: null,
          placed: [],
          reach: null,
        };
        return { kind: "ok", value: { move, check, ...rest } };
      },
    };
    const play = createPlay({
      view,
      seat: () => 0,
      engine: () => engine,
      content: () => content,
      open: () => broken.closed !== true,
      send: (command) => sent.push(command),
      board: board as unknown as BoardModel,
    });
    return { play, board, setView, dispose };
  });
  flush();
  const act = (run: () => void) => {
    run();
    flush();
  };
  const tap = (unit: number | null, x = 0, y = 0) => act(() => made.play.tap(unit, { x, y }));
  const show = (decision: Decision) => act(() => made.setView(viewOf(decision)));
  const choose = (label: string) =>
    act(() => {
      const found = made.play
        .menu()
        ?.rows.flat()
        .find((entry) => entry.label === label);
      if (found === undefined) throw new Error(`No entry "${label}".`);
      found.choose();
    });
  const labels = () =>
    made.play
      .menu()
      ?.rows.flat()
      .map((entry) => entry.label) ?? [];
  return { ...made, sent, act, tap, show, choose, labels };
}

describe("line of sight", () => {
  it("aims at a tapped Unit, and a second tap on the aim selects it", () => {
    const { board, tap, act, dispose } = setup(["hold"]);
    tap(1);
    act(() => toggleTool("line_of_sight"));
    tap(8);
    expect(board.setSightTarget).toHaveBeenLastCalledWith(8);
    expect(board.selected()).toBe(1);
    tap(8);
    expect(board.observer()).toBe(8);
    expect(board.sightTarget()).toBeNull();
    tap(8);
    expect(board.setSightTarget).toHaveBeenCalledTimes(1);
    act(() => toggleTool("line_of_sight"));
    dispose();
  });
});

describe("attacks", () => {
  it("offers the weapons of the Assault Phase that a Model carries, then their targets", () => {
    const { play, board, tap, act, labels, dispose } = setup(["ranged_attack", "hold"]);
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    // The sole usable weapon is picked at once, and no row offers it.
    expect(labels()).toEqual(["Gauss Rifle at Marauders: 6 dice"]);
    expect(board.setMarked).toHaveBeenLastCalledWith([8]);
    expect(play.badges()).toEqual([]);
    tap(8);
    expect(play.badges()).toEqual([{ unit: 8, text: "6" }]);
    expect(play.staged()).toEqual({
      kind: "ranged_attack",
      unit: 1,
      weapon: 0,
      target: 8,
      spotter: null,
      uses: null,
      // The tap names the Model of the target nearest it, for a Blast Template.
      target_model: 0,
      template_at: null,
      flamers: [],
      close_ranks: null,
    });
    dispose();
  });

  it("centres a Blast Template on the Model of the target nearest the tap", () => {
    const { play, tap, act, dispose } = setup(["ranged_attack", "hold"]);
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    tap(8, 1500, 1450);
    expect(play.staged()).toMatchObject({ target: 8, target_model: 1 });
    dispose();
  });

  it("slides a Blast Template by dragging the target, and a cancelled drag puts it back", () => {
    const { play, tap, act, dispose } = setup(["ranged_attack", "hold"], activation(), {
      blast: true,
    });
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    expect(play.draggable(foe)).toBe(false);
    tap(8, 1500, 500);
    expect(play.draggable(foe)).toBe(true);
    expect(play.draggable(other)).toBe(false);
    const drag = (phase: "move" | "end" | "cancel", model: number, x: number, y: number) =>
      act(() => play.drag({ phase, unit: 8, leading_model: model, to: { x, y } }));
    // The Marauder's base is 50, the template 250: the centre stays within 200 of it.
    drag("move", 1, 1500, 1800);
    expect(play.staged()).toMatchObject({ target_model: 1, template_at: { x: 1500, y: 1700 } });
    drag("cancel", 1, 1500, 1800);
    expect(play.staged()).toMatchObject({ target_model: 0, template_at: null });
    drag("move", 0, 1600, 500);
    drag("end", 0, 1600, 500);
    expect(play.staged()).toMatchObject({ target_model: 0, template_at: { x: 1600, y: 500 } });
    dispose();
  });

  it("returns a cancelled drag to no Model when the target was picked from the menu", () => {
    const { play, tap, act, choose, dispose } = setup(["ranged_attack", "hold"], activation(), {
      blast: true,
    });
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    choose("Gauss Rifle at Marauders: 6 dice");
    expect(play.staged()).toMatchObject({ target_model: null });
    const drag = (phase: "move" | "cancel", x: number) =>
      act(() => play.drag({ phase, unit: 8, leading_model: 1, to: { x, y: 1500 } }));
    drag("move", 1500);
    drag("move", 1600);
    expect(play.staged()).toMatchObject({ target_model: 1 });
    drag("cancel", 1600);
    expect(play.staged()).toMatchObject({ target_model: null, template_at: null });
    dispose();
  });

  it("aims a Close Combat Attack at the Engaged enemies with a combat weapon", () => {
    const { play, tap, labels, choose, dispose } = setup(["close_combat_attack"]);
    tap(1);
    expect(labels()).toEqual(["Bayonet at Marauders: 4 dice"]);
    choose("Bayonet at Marauders: 4 dice");
    expect(play.staged()).toMatchObject({ kind: "close_combat_attack", weapon: 1, target: 9 });
    dispose();
  });
});

describe("targeting Reactions", () => {
  const window: Decision = {
    reaction_window: {
      player: 0,
      trigger: { attack_declared: { unit: 1, weapon: "rifle", target: 8, redirectable: [] } },
    },
  } as unknown as Decision;
  const asking = () => {
    const broken = { reactions: ["shaped_blast", "smart_shells"] };
    const made = setup(["ranged_attack", "hold"], activation(), broken);
    made.tap(1);
    made.act(() => made.play.chooseAction("ranged_attack"));
    return { ...made, broken };
  };
  const declined = () => {
    const made = asking();
    made.choose("Don't use shaped_blast");
    made.choose("Don't use smart_shells");
    made.tap(8);
    made.act(() => made.play.confirm());
    expect(made.sent).toEqual([{ ranged_attack: expect.objectContaining({ uses: null }) }]);
    return made;
  };

  it("keeps the Ranged Attack armed when an enemy is tapped before the answer", () => {
    const { play, board, tap, labels, dispose } = asking();
    tap(8);
    expect(board.selected()).toBe(1);
    expect(play.action()).toBe("ranged_attack");
    expect(labels()).toEqual(["Use shaped_blast", "Don't use shaped_blast"]);
    dispose();
  });

  it("does not ask again in the attack's own Reaction Window", () => {
    const { sent, show, dispose } = declined();
    show(window);
    expect(sent.slice(1)).toEqual([{ decline_reaction: {} }]);
    dispose();
  });

  it("leaves the window open for the other Reactions, without the declined ones", () => {
    const { sent, broken, show, labels, dispose } = declined();
    broken.reactions.push("overcharge");
    show(window);
    expect(sent).toHaveLength(1);
    expect(labels()).toEqual(["Decline", "overcharge (Marine)"]);
    dispose();
  });
});

describe("a Close Combat Attack the engine cannot answer", () => {
  it("says why", () => {
    const failed = { targets: "The engine could not measure." };
    const { play, tap, dispose } = setup(["close_combat_attack"], activation(), failed);
    tap(1);
    expect(play.menu()?.note).toBe("The engine could not measure.");
    dispose();
  });
});

describe("a Charge", () => {
  it("toggles several targets, led by the own Model last tapped", () => {
    const { play, tap, act, dispose } = setup(["charge", "hold"]);
    tap(1);
    act(() => play.chooseAction("charge"));
    tap(8);
    tap(9);
    tap(1, 700, 500);
    const charge = { kind: "declare_charge", unit: 1 };
    expect(play.staged()).toEqual({ ...charge, leader: 1, targets: [8, 9] });
    tap(8);
    expect(play.staged()).toEqual({ ...charge, leader: 1, targets: [9] });
    tap(9);
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("is led by the Model needing the lowest roll, not Model 0", () => {
    const needs = () => ({ 8: [5, 2], 9: [null, 4] });
    const { play, tap, act, dispose } = setup(["charge", "hold"], activation(), { needs });
    tap(1);
    act(() => play.chooseAction("charge"));
    tap(8);
    expect(play.staged()).toEqual({ kind: "declare_charge", unit: 1, leader: 1, targets: [8] });
    dispose();
  });

  // Faces for one end Engaged with the chosen targets and the listed one.
  const joint = (chosen: number[]) => {
    if (chosen.length === 0) return { 8: [2, 4], 9: [4, 3] };
    if (chosen.length === 2) return { 8: [6, 5], 9: [6, 5] };
    return chosen[0] === 8 ? { 8: [2, 4], 9: [6, 5] } : { 8: [null, null], 9: [4, 3] };
  };

  it("labels a target with what the Model picked for it would need", () => {
    const { play, tap, act, labels, dispose } = setup(["charge"], activation(), { needs: joint });
    tap(1);
    act(() => play.chooseAction("charge"));
    expect(labels()).toEqual(["Charge Marauders: 2+", "Charge Marauders: 3+"]);
    tap(8);
    expect(labels()).toEqual(["Charge Marauders: 2+", "Charge Marauders: 5+"]);
    dispose();
  });

  it("rings the Leading Model on the board, and moves the ring to a Model tapped by hand", () => {
    const { play, board, tap, act, dispose } = setup(["charge"], activation(), { needs: joint });
    tap(1);
    act(() => play.chooseAction("charge"));
    expect(board.setLeaderRing).toHaveBeenLastCalledWith({ unit: 1, model: 0 });
    tap(8);
    tap(9);
    expect(board.setLeaderRing).toHaveBeenLastCalledWith({ unit: 1, model: 1 });
    tap(1, 500, 500);
    expect(board.setLeaderRing).toHaveBeenLastCalledWith({ unit: 1, model: 0 });
    dispose();
  });

  it("clears the Leading Model ring when another Action is chosen", () => {
    const { play, board, tap, act, dispose } = setup(["charge", "hold"], activation());
    tap(1);
    act(() => play.chooseAction("charge"));
    expect(board.setLeaderRing).toHaveBeenLastCalledWith({ unit: 1, model: 0 });
    act(() => play.chooseAction("hold"));
    expect(board.setLeaderRing).toHaveBeenLastCalledWith(null);
    dispose();
  });

  it("shows on every chosen target the one roll that Engages them all", () => {
    const { play, tap, act, dispose } = setup(["charge"], activation(), { needs: joint });
    tap(1);
    act(() => play.chooseAction("charge"));
    tap(8);
    expect(play.badges()).toEqual([{ unit: 8, text: "2+" }]);
    tap(9);
    expect(play.staged()).toMatchObject({ leader: 1, targets: [8, 9] });
    expect(play.badges()).toEqual([
      { unit: 8, text: "5+" },
      { unit: 9, text: "5+" },
    ]);
    tap(1, 500, 500);
    expect(play.badges()).toEqual([
      { unit: 8, text: "6+" },
      { unit: 9, text: "6+" },
    ]);
    dispose();
  });

  it("shows a dash when no roll is enough, and a hand-picked Model keeps its own labels", () => {
    const needs = () => ({ 8: [null, 2], 9: [4, 3] });
    const { play, tap, act, labels, dispose } = setup(["charge"], activation(), { needs });
    tap(1);
    act(() => play.chooseAction("charge"));
    tap(1, 500, 500);
    tap(8);
    expect(play.badges()).toEqual([{ unit: 8, text: "—" }]);
    expect(labels()).toEqual(["Charge Marauders: —", "Charge Marauders: 4+"]);
    dispose();
  });

  it("stages the move from the decision, with the declared leader and targets", () => {
    const { play, board, tap, show, act, dispose } = setup(["charge", "hold"]);
    tap(1);
    act(() => play.chooseAction("charge"));
    tap(1, 700, 500);
    tap(8);
    act(() => play.confirm());
    act(() => play.received([{ charge_declared: { unit: 1, targets: [8] } }], null));
    show({ charge_move: { player: 0, unit: 1, distance: 3600 } });
    expect(board.setReach).toHaveBeenLastCalledWith({
      unit: 1,
      leader: 1,
      distance: 3000,
      facing: null,
      ability: null,
      close_ranks: false,
      charge_targets: [8],
    });
    expect(board.selected()).toBe(1);
    // Another Unit cannot be picked up while the move is owed.
    tap(9);
    expect(board.selected()).toBe(1);
    tap(null, 1400, 500);
    expect(board.setDraft).toHaveBeenLastCalledWith(
      {
        kind: "charge",
        unit: 1,
        leader: 1,
        to: { x: 1400, y: 500 },
        waypoints: null,
        distance: 3600,
        charge_targets: [8],
        ability: null,
        facing: null,
      },
      null,
    );
    expect(play.preview().lines).toEqual(['Charge 5.40"']);
    expect(play.confirmable()).toBe(true);
    dispose();
  });

  it("asks the engine about a Charge whose targets are not known, and leaves it to Confirm", () => {
    const owed = { charge_move: { player: 0, unit: 1, distance: 700 } };
    // The engine judges an unknown declaration itself; what it still refuses is shown, sendable.
    const { play, board, tap, dispose } = setup([], owed, { problem: "no_way" });
    tap(null, 900, 500);
    expect(board.setDraft).toHaveBeenLastCalledWith(
      expect.objectContaining({ kind: "charge", charge_targets: [] }),
      null,
    );
    expect(play.preview().lines).toEqual([
      'Charge 5.40"',
      "There is no way there.",
      "The declared Leading Model and targets are not known here; Confirm checks them.",
    ]);
    expect(play.confirmable()).toBe(true);
    dispose();
  });

  it("after a reload reads the declared leader and targets off the view", () => {
    const { board, tap, setView, act, dispose } = setup([]);
    const owed: Decision = { charge_move: { player: 0, unit: 1, distance: 3600 } };
    act(() => setView({ ...viewOf(owed), charge: { unit: 1, leader: 1, targets: [8] } }));
    tap(null, 1400, 500);
    expect(board.setDraft).toHaveBeenLastCalledWith(
      expect.objectContaining({ leader: 1, charge_targets: [8] }),
      null,
    );
    dispose();
  });

  it("takes the view's leader over a default when another tab declared the Charge", () => {
    const { play, board, tap, setView, act, dispose } = setup([]);
    // The declaration was heard, but this tab never sent it, so it does not know the leader.
    act(() => play.received([{ charge_declared: { unit: 1, targets: [8] } }], null));
    const owed: Decision = { charge_move: { player: 0, unit: 1, distance: 3600 } };
    act(() => setView({ ...viewOf(owed), charge: { unit: 1, leader: 1, targets: [8] } }));
    tap(null, 1400, 500);
    expect(board.setDraft).toHaveBeenLastCalledWith(
      expect.objectContaining({ leader: 1, charge_targets: [8] }),
      null,
    );
    dispose();
  });

  it("leaves a declared target that has left the battlefield for the engine to drop", () => {
    const { play, board, tap, show, act, dispose } = setup([]);
    act(() => play.received([{ charge_declared: { unit: 1, targets: [8, 99] } }], null));
    show({ charge_move: { player: 0, unit: 1, distance: 700 } });
    tap(null, 900, 500);
    expect(board.setDraft).toHaveBeenLastCalledWith(
      expect.objectContaining({ kind: "charge", charge_targets: [8, 99] }),
      null,
    );
    dispose();
  });
});

describe("mission actions", () => {
  it("lists the Markers on the battlefield by distance, and sabotages up or down", () => {
    const { play, tap, act, labels, choose, dispose } = setup(["sabotage", "hold"]);
    tap(1);
    act(() => play.chooseAction("sabotage"));
    expect(labels()).toEqual(["Up", "Down", "Mission Marker 2", "Mission Marker 1"]);
    choose("Mission Marker 2");
    const staged = { kind: "mission_action", unit: 1, marker: 1 };
    expect(play.staged()).toEqual({ ...staged, action: "sabotage_up" });
    choose("Down");
    expect(play.staged()).toEqual({ ...staged, action: "sabotage_down" });
    dispose();
  });
});

describe("casualties", () => {
  const asked: Decision = {
    casualties: { player: 0, unit: 1, removable_max: 1, default: [1], eligible: 3 },
  };

  it("offers the legal Models on the board and sends what is tapped", () => {
    const { play, board, sent, tap, labels, act, dispose } = setup([], asked);
    expect(board.setCasualties).toHaveBeenLastCalledWith({ unit: 1, legal: [0, 1], picked: [] });
    expect(play.confirmable()).toBe(false);
    tap(1, 700, 500);
    expect(play.staged()).toEqual({ kind: "remove_casualties", models: [1], next: [] });
    expect(board.setCasualties).toHaveBeenLastCalledWith({ unit: 1, legal: [], picked: [1] });
    expect(labels()).toEqual(["Model 2 (1st)"]);
    act(() => play.confirm());
    expect(sent).toEqual([{ remove_casualties: { models: [1] } }]);
    dispose();
  });

  it("leaves a tap on the losing Unit alone when the casualties are not yours", () => {
    const theirs: Decision = {
      casualties: { player: 1, unit: 1, removable_max: 1, default: [1], eligible: 3 },
    };
    const { board, tap, dispose } = setup([], theirs);
    tap(1, 700, 500);
    expect(board.select).toHaveBeenLastCalledWith(1);
    dispose();
  });

  it("takes a pick back on a second tap, and on Esc", () => {
    const { play, tap, act, dispose } = setup([], asked);
    tap(1, 700, 500);
    tap(1, 700, 500);
    expect(play.staged()).toMatchObject({ models: [] });
    tap(1, 500, 500);
    act(() => play.back());
    expect(play.staged()).toMatchObject({ models: [] });
    dispose();
  });

  it("picks what the rules force without being asked, and keeps it picked", () => {
    const { play, tap, dispose } = setup([], asked, { forced: true });
    expect(play.staged()).toMatchObject({ models: [0], next: [1] });
    tap(1, 500, 500);
    expect(play.staged()).toMatchObject({ models: [0], next: [1] });
    dispose();
  });
});

describe("arm then fire", () => {
  const fires = (play: ReturnType<typeof setup>["play"]) =>
    play
      .menu()
      ?.rows.flat()
      .map((entry) => entry.fires !== false);

  it("never lets a casualty entry fire", () => {
    const { play, labels, dispose } = setup([], {
      casualties: { player: 0, unit: 1, removable_max: 1, default: [1], eligible: 3 },
    });
    expect(fires(play)).toEqual([false, false]);
    expect(labels()).toHaveLength(2);
    dispose();
  });

  it("lets only target entries fire: weapons are selectors, Charge targets toggle", () => {
    const { play, tap, act, dispose } = setup(["ranged_attack", "charge", "hold"]);
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    const [weapons, targets] = play.menu()?.rows ?? [];
    expect(weapons).toEqual([]);
    expect(targets?.map((entry) => entry.fires)).toEqual([undefined]);
    // Targets are picked on the board: the panel hides their chips.
    expect(targets?.every((entry) => entry.onBoard)).toBe(true);
    // Nothing else to show: the card hides until a chip is focused.
    expect(cardQuiet(play)).toBe(true);
    act(() => play.chooseAction("charge"));
    expect(fires(play)).toEqual([false, false]);
    // The Leading Model is ringed on the board, so no card says who leads.
    expect(cardQuiet(play)).toBe(true);
    const [row] = play.menu()?.rows ?? [];
    expect(rowClassOf(row ?? [])).toContain("sr-only");
    dispose();
  });

  it("never lets a Marker or a Sabotage way fire", () => {
    const { play, tap, act, dispose } = setup(["sabotage", "hold"]);
    tap(1);
    act(() => play.chooseAction("sabotage"));
    expect(fires(play)).toEqual([false, false, false, false]);
    dispose();
  });

  it("arms an Action on the first fire and sends it on the second", () => {
    const { play, sent, tap, act, dispose } = setup(["move", "hold"]);
    tap(1);
    act(() => play.fire(hold));
    expect(play.armed(hold)).toBe(true);
    expect(play.ready(hold)).toBe(true);
    expect(sent).toEqual([]);
    act(() => play.fire(hold));
    expect(sent).toEqual([{ hold: { unit: 1 } }]);
    dispose();
  });

  it("fires a staged attack when its target is tapped again", () => {
    const { play, sent, tap, act, dispose } = setup(["ranged_attack", "hold"]);
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    tap(8);
    expect(sent).toEqual([]);
    tap(8);
    expect(sent).toHaveLength(1);
    expect(sent[0]).toHaveProperty("ranged_attack.target", 8);
    dispose();
  });

  it("does not send on re-tapping the staged target while it is not ready", () => {
    const closed = { closed: true };
    const { play, sent, tap, act, dispose } = setup(["ranged_attack"], activation(), closed);
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    tap(8);
    expect(play.confirmable()).toBe(false);
    tap(8);
    expect(sent).toEqual([]);
    dispose();
  });

  it("does not fire on re-tapping a target while nothing is confirmable", () => {
    const { play, sent, tap, act, dispose } = setup(["ranged_attack", "hold"]);
    tap(1);
    act(() => play.chooseAction("ranged_attack"));
    tap(8);
    tap(8);
    tap(8);
    expect(sent).toHaveLength(1);
    dispose();
  });

  it("does not send an armed Action that is not ready, nor drop its pick", () => {
    const { play, sent, tap, act, dispose } = setup(["move", "hold"]);
    tap(1);
    act(() => play.fire({ kind: "action", action: "move" }));
    act(() => play.fire({ kind: "action", action: "move" }));
    expect(sent).toEqual([]);
    expect(play.action()).toBe("move");
    dispose();
  });

  it("disarms an armed Action on back, then deselects the Unit", () => {
    const { play, board, tap, act, dispose } = setup(["move", "hold"]);
    tap(1);
    act(() => play.chooseAction("move"));
    act(play.back);
    expect(play.action()).toBeNull();
    expect(board.select).not.toHaveBeenLastCalledWith(null);
    act(play.back);
    expect(board.select).toHaveBeenLastCalledWith(null);
    dispose();
  });

  it("resumes an owed Charge move on back, and never deselects while locked", () => {
    const owed = { charge_move: { player: 0, unit: 1, distance: 3600 } };
    const { play, board, tap, act, dispose } = setup([], owed);
    tap(null, 900, 500);
    expect(play.staged()).toMatchObject({ kind: "charge_move" });
    act(play.back);
    expect(play.staged()).toBeNull();
    act(play.back);
    expect(board.select).not.toHaveBeenCalledWith(null);
    expect(board.selected()).toBe(1);
    dispose();
  });

  it("keeps an ability input's pick owed on back, and never deselects while locked", () => {
    const input = {
      ability_input: { player: 0, owner: { unit: 1 }, ability: "orders", kind: "targets" },
    } as unknown as Decision;
    const { play, board, act, dispose } = setup([], input);
    act(play.back);
    act(play.back);
    expect(board.select).not.toHaveBeenCalledWith(null);
    expect(play.decision()).toEqual(input);
    dispose();
  });
});
