import { createEffect, createRoot, createSignal, flush } from "solid-js";
import { afterEach, describe, expect, it, vi } from "vitest";
import { settings_default } from "../../data/settings-schema";
import type { Settings } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { empty_tray } from "./dice-timing";
import { banners_queued_max, createFeedback } from "./feedback";

const viewOf = () => ({ units: [] }) as unknown as GameView;
const events: Event[] = [
  { dice_rolled: { results: [6], player: 0, purpose: "hit", target_number: 4 } },
  { player_passed: { player: 1 } },
];

const feed = (feedback: { feed: () => { text: string }[] }) => feedback.feed().at(-1)?.text;
let now_ms = 1000;
afterEach(() => {
  now_ms = 1000;
  vi.useRealTimers();
});

function setup(settings: Settings = settings_default, seat: number | null = 0) {
  const first = viewOf();
  const made = createRoot((dispose) => {
    const [view, setView] = createSignal(first);
    const feedback = createFeedback({
      view,
      content: () => ({ units: [] }) as unknown as ContentData,
      names: () => ["Mira", "Vex"],
      settings: () => settings,
      now_ms: () => now_ms,
      seat: () => seat,
    });
    return { feedback, setView, dispose };
  });
  flush();
  /** As the channel does it: the view first, then its events. */
  const update = (told: Event[] | null, view: GameView = viewOf()) => {
    made.setView(view);
    if (told !== null) made.feedback.received(told);
    flush();
  };
  return { ...made, first, update };
}

/** As `setup`, with the score review open until `setHeld(false)`. */
function setupHeld(held_at_first = true, throwing = false) {
  const made = createRoot((dispose) => {
    const [view, setView] = createSignal(viewOf());
    const [held, setHeld] = createSignal(held_at_first);
    const feedback = createFeedback({
      view,
      content: () => ({ units: [] }) as unknown as ContentData,
      names: () => ["Mira", "Vex"],
      settings: () => settings_default,
      now_ms: () => 1000,
      seat: () => {
        if (throwing) throw new Error("boom");
        return 0;
      },
      held,
    });
    return { feedback: { ...feedback, view }, setView, setHeld, dispose };
  });
  flush();
  const update = (told: Event[]) => {
    made.setView(viewOf());
    made.feedback.received(told);
    flush();
  };
  return { ...made, update };
}

describe("createFeedback", () => {
  it("queues the rolls, says the last line and glides from the view before", () => {
    const { feedback, first, update, dispose } = setup();
    update(events);
    expect(feedback.tray().queue).toHaveLength(1);
    expect(feed(feedback)).toBe("Vex passed.");
    expect(feedback.glide()).toEqual({ from: first, started_ms: 1000, duration_ms: 300 });
    dispose();
  });

  it("tells what comes before the next Round now, and the Round's news after the review", () => {
    const { feedback, update, setHeld, dispose } = setupHeld();
    update([...events, { round_started: { round: 2 } } as Event]);
    expect(feedback.tray().queue).toHaveLength(1);
    expect(feedback.feed()).not.toEqual([]);
    expect(feedback.banners()).toEqual([]);
    expect(feedback.settled()).toBe(true);
    expect(feedback.ready()).toBe(false);
    setHeld(false);
    flush();
    expect(feedback.banners().map((banner) => banner.title)).toEqual(["Round 2"]);
    expect(feedback.ready()).toBe(false);
    dispose();
  });

  it("is never ready in the flush a phase's view lands", () => {
    vi.useFakeTimers();
    const { feedback, setView, dispose } = setupHeld(false);
    const log: { view: GameView; ready: boolean; settled: boolean }[] = [];
    createRoot(() => {
      createEffect(
        () => ({ view: feedback.view(), ready: feedback.ready(), settled: feedback.settled() }),
        (entry) => void log.push(entry),
      );
    });
    flush();
    const next = viewOf();
    setView(next);
    feedback.received([{ phase_started: { phase: "movement" } } as Event]);
    flush();
    const early = log.filter((entry) => entry.view === next && (entry.ready || entry.settled));
    expect(early).toEqual([]);
    expect(feedback.ready()).toBe(false);
    vi.advanceTimersByTime(1400);
    flush();
    expect(feedback.ready()).toBe(true);
    dispose();
  });

  it("opens the score table only after the banners before it, then goes on with the Round", () => {
    vi.useFakeTimers();
    const { feedback, update, setHeld, dispose } = setupHeld();
    const titles = () => feedback.banners().map((banner) => banner.title);
    update([
      { phase_started: { phase: "combat" } },
      { phase_started: { phase: "scoring" } },
      { round_started: { round: 3 } },
      { phase_started: { phase: "movement" } },
    ] as Event[]);
    expect(titles()).toEqual(["Combat Phase"]);
    expect(feedback.settled()).toBe(false);
    vi.advanceTimersByTime(1400);
    flush();
    expect(titles()).toEqual(["Scoring Phase"]);
    expect(feedback.settled()).toBe(false);
    vi.advanceTimersByTime(1400);
    flush();
    expect(titles()).toEqual([]);
    expect(feedback.settled()).toBe(true);
    expect(feedback.ready()).toBe(false);
    setHeld(false);
    flush();
    expect(titles()).toEqual(["Round 3"]);
    expect(feedback.ready()).toBe(false);
    vi.advanceTimersByTime(1400);
    flush();
    expect(titles()).toEqual(["Movement Phase"]);
    vi.advanceTimersByTime(1400);
    flush();
    expect(feedback.ready()).toBe(true);
    dispose();
  });

  it("tells an arrival without a new Round while held", () => {
    const { feedback, update, dispose } = setupHeld();
    update(events);
    expect(feedback.tray().queue).toHaveLength(1);
    expect(feedback.ready()).toBe(true);
    dispose();
  });

  it("opens the gates even if telling throws", () => {
    const fail = vi.spyOn(console, "error").mockImplementation(() => {});
    const { feedback, update, dispose } = setupHeld(false, true);
    update(events);
    expect(fail).toHaveBeenCalled();
    expect(feedback.ready()).toBe(true);
    fail.mockRestore();
    dispose();
  });

  it("keeps the gates open for a view that comes with no events", () => {
    const { feedback, update, dispose } = setupHeld(false);
    update([]);
    expect(feedback.settled()).toBe(true);
    expect(feedback.ready()).toBe(true);
    dispose();
  });

  it("forgets what was kept when cleared", () => {
    const { feedback, update, dispose } = setupHeld();
    update([{ round_started: { round: 2 } } as Event]);
    expect(feedback.ready()).toBe(false);
    feedback.clear();
    flush();
    expect(feedback.ready()).toBe(true);
    dispose();
  });

  it("forgets the rolls, lines and banners when cleared", () => {
    const { feedback, update, dispose } = setup();
    update([...events, { round_started: { round: 2 } } as Event]);
    expect(feedback.banners()).not.toEqual([]);
    feedback.clear();
    flush();
    expect(feedback.tray()).toEqual(empty_tray);
    expect(feedback.feed()).toEqual([]);
    expect(feedback.banners()).toEqual([]);
    dispose();
  });

  it("does not glide to a view that came without events", () => {
    const { feedback, update, dispose } = setup();
    update(events);
    update(null);
    expect(feedback.glide()).toBeNull();
    dispose();
  });

  it("keeps a running glide when the same view is published again", () => {
    const held = createRoot((dispose) => {
      const [room, setRoom] = createSignal({ view: viewOf() });
      const feedback = createFeedback({
        view: () => room().view,
        content: () => ({ units: [] }) as unknown as ContentData,
        names: () => ["Mira", "Vex"],
        settings: () => settings_default,
        now_ms: () => 1000,
        seat: () => 0,
      });
      return { feedback, setRoom, dispose };
    });
    flush();
    held.setRoom({ view: viewOf() });
    held.feedback.received(events);
    flush();
    const glide = held.feedback.glide();
    held.setRoom((room) => ({ ...room }));
    flush();
    expect(glide).not.toBeNull();
    expect(held.feedback.glide()).toBe(glide);
    held.dispose();
  });

  it("does not tell a roll's faces before the tray shows them", () => {
    const { feedback, update, dispose } = setup();
    update(events.slice(0, 1));
    expect(feed(feedback)).toBe("Mira, Hit Roll.");
    dispose();
  });

  it("settles at once and glides not at all with reduced motion", () => {
    const { feedback, update, dispose } = setup({ ...settings_default, reduced_motion: true });
    update(events);
    expect(feedback.tray().queue).toEqual([]);
    expect(feedback.tray().settled).toHaveLength(1);
    expect(feedback.glide()).toBeNull();
    dispose();
  });

  it("settles at once with Instant dice", () => {
    const gameplay = { ...settings_default.gameplay, instant_dice: true };
    const { feedback, update, dispose } = setup({ ...settings_default, gameplay });
    update(events);
    expect(feedback.tray().queue).toEqual([]);
    expect(feedback.tray().settled).toHaveLength(1);
    dispose();
  });

  it("keeps no tray with dice rolls off", () => {
    const gameplay = { ...settings_default.gameplay, show_dice_rolls: false };
    const { feedback, update, dispose } = setup({ ...settings_default, gameplay });
    update(events);
    expect(feedback.tray().queue).toEqual([]);
    expect(feedback.tray().settled).toEqual([]);
    dispose();
  });

  it("treats a dice time of 0 as dice rolls off", () => {
    const gameplay = { ...settings_default.gameplay, dice_hold_ms: 0 };
    const { feedback, update, dispose } = setup({ ...settings_default, gameplay });
    update(events.slice(0, 1));
    expect(feedback.tray()).toEqual(empty_tray);
    expect(feed(feedback)).toBe("Mira, Hit Roll: 6 (4+, 1 success).");
    dispose();
  });

  it("holds the faces for the player's dice time", () => {
    vi.useFakeTimers();
    const gameplay = { ...settings_default.gameplay, instant_dice: true, dice_hold_ms: 500 };
    const { feedback, update, dispose } = setup({ ...settings_default, gameplay });
    update(events);
    now_ms += 499;
    vi.advanceTimersByTime(80);
    flush();
    expect(feedback.tray().settled).toHaveLength(1);
    now_ms += 1;
    vi.advanceTimersByTime(80);
    flush();
    expect(feedback.tray()).toEqual(empty_tray);
    dispose();
  });

  it("keeps the last 3 lines in the feed", () => {
    const { feedback, update, dispose } = setup();
    update([1, 2, 3, 4].map((player) => ({ player_passed: { player: player % 2 } })));
    expect(feedback.feed()).toHaveLength(3);
    dispose();
  });

  it("announces a round, then your activation", () => {
    vi.useFakeTimers();
    const { feedback, update, dispose } = setup();
    update([
      { round_started: { round: 2 } } as Event,
      { phase_started: { round: 2, phase: "movement" } },
      { activation_started: { player: 0 } },
    ]);
    const titles = () => feedback.banners().map((banner) => banner.title);
    expect(titles()).toEqual(["Round 2"]);
    vi.advanceTimersByTime(1400);
    flush();
    expect(titles()).toEqual(["Movement Phase"]);
    vi.advanceTimersByTime(1400);
    flush();
    expect(titles()).toEqual(["Your activation"]);
    dispose();
  });

  it("fades a feed line, then drops it, at the player's game speed", () => {
    vi.useFakeTimers();
    const { feedback, update, dispose } = setup();
    update([{ player_passed: { player: 1 } }]);
    now_ms += 5700;
    vi.advanceTimersByTime(100);
    flush();
    expect(feedback.feed()).toHaveLength(1);
    expect(feedback.fading()).toEqual([feedback.feed()[0]?.id]);
    now_ms += 400;
    vi.advanceTimersByTime(100);
    flush();
    expect(feedback.feed()).toEqual([]);
    dispose();
  });

  it("takes a banner down after its time", () => {
    vi.useFakeTimers();
    const { feedback, update, dispose } = setup();
    update([{ activation_started: { player: 0 } }]);
    expect(feedback.banners()).toHaveLength(1);
    vi.advanceTimersByTime(1500);
    flush();
    expect(feedback.banners()).toEqual([]);
    dispose();
  });

  it("shows one big banner at a time, the next once the one before has gone", () => {
    vi.useFakeTimers();
    const { feedback, update, dispose } = setup();
    update([
      { phase_started: { round: 2, phase: "combat" } },
      { phase_started: { round: 2, phase: "scoring" } },
    ]);
    const titles = () => feedback.banners().map((banner) => banner.title);
    expect(titles()).toEqual(["Combat Phase"]);
    vi.advanceTimersByTime(1400);
    flush();
    expect(titles()).toEqual(["Scoring Phase"]);
    vi.advanceTimersByTime(1400);
    flush();
    expect(titles()).toEqual([]);
    dispose();
  });

  it("drops the oldest waiting big banner past the limit", () => {
    vi.useFakeTimers();
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const { feedback, dispose } = setup();
    const titles = Array.from({ length: banners_queued_max + 3 }, (_, at) => `${at}`);
    feedback.announce(titles.map((title) => ({ kind: "big", title, ms: 100 })));
    const seen: string[] = [];
    for (let turn = 0; turn < titles.length; turn++) {
      flush();
      seen.push(...feedback.banners().map((banner) => banner.title));
      vi.advanceTimersByTime(100);
    }
    expect(seen).toEqual(["0", ...titles.slice(-banners_queued_max)]);
    expect(warn).toHaveBeenCalledTimes(1);
    warn.mockRestore();
    dispose();
  });

  it("forgets the banners still waiting when cleared", () => {
    vi.useFakeTimers();
    const { feedback, dispose } = setup();
    feedback.announce([
      { kind: "big", title: "one", ms: 100 },
      { kind: "big", title: "two", ms: 100 },
    ]);
    feedback.clear();
    feedback.announce([{ kind: "big", title: "after", ms: 100 }]);
    flush();
    expect(feedback.banners().map((banner) => banner.title)).toEqual(["after"]);
    vi.advanceTimersByTime(100);
    flush();
    expect(feedback.banners()).toEqual([]);
    dispose();
  });

  it("drops a waiting Your activation once something else has happened", () => {
    vi.useFakeTimers();
    const { feedback, update, dispose } = setup();
    update([
      { phase_started: { round: 2, phase: "movement" } },
      { activation_started: { player: 0 } },
    ]);
    update([{ player_passed: { player: 0 } }]);
    vi.advanceTimersByTime(1400);
    flush();
    expect(feedback.banners()).toEqual([]);
    dispose();
  });

  it("drops a waiting Your activation that a later big banner overtakes", () => {
    vi.useFakeTimers();
    const { feedback, update, dispose } = setup();
    update([
      { phase_started: { round: 2, phase: "movement" } },
      { activation_started: { player: 0 } },
      { phase_started: { round: 2, phase: "assault" } },
    ]);
    vi.advanceTimersByTime(1400);
    flush();
    expect(feedback.banners().map((banner) => banner.title)).toEqual(["Assault Phase"]);
    dispose();
  });

  it("is announcing until the last big banner has gone", () => {
    vi.useFakeTimers();
    const { feedback, dispose } = setup();
    expect(feedback.settled()).toBe(true);
    feedback.announce([
      { kind: "big", title: "one", ms: 100 },
      { kind: "big", title: "two", ms: 100 },
    ]);
    flush();
    expect(feedback.settled()).toBe(false);
    vi.advanceTimersByTime(199);
    flush();
    expect(feedback.settled()).toBe(false);
    vi.advanceTimersByTime(1);
    flush();
    expect(feedback.settled()).toBe(true);
    dispose();
  });

  it("is announcing while a small banner is up, but not announcingBig", () => {
    vi.useFakeTimers();
    const { feedback, dispose } = setup();
    feedback.announce([{ kind: "small", title: "s", ms: 100 }]);
    flush();
    expect(feedback.settled()).toBe(false);
    expect(feedback.announcingBig()).toBe(false);
    vi.advanceTimersByTime(100);
    flush();
    expect(feedback.settled()).toBe(true);
    dispose();
  });

  it("makes a small banner wait for the big one up, and the reverse", () => {
    vi.useFakeTimers();
    const { feedback, dispose } = setup();
    const titles = () => feedback.banners().map((banner) => banner.title);
    for (const kinds of [
      ["big", "small"],
      ["small", "big"],
    ] as const) {
      feedback.announce(kinds.map((kind) => ({ kind, title: kind, ms: 100 })));
      flush();
      expect(titles()).toEqual([kinds[0]]);
      vi.advanceTimersByTime(100);
      flush();
      expect(titles()).toEqual([kinds[1]]);
      vi.advanceTimersByTime(100);
      flush();
      expect(titles()).toEqual([]);
    }
    dispose();
  });

  it("drops a waiting small banner that lapses when news comes", () => {
    vi.useFakeTimers();
    const { feedback, dispose } = setup();
    feedback.announce([{ kind: "big", title: "big", ms: 100 }]);
    feedback.announce([{ kind: "small", title: "small", ms: 100, lapses: true }]);
    feedback.announce([]);
    vi.advanceTimersByTime(100);
    flush();
    expect(feedback.banners()).toEqual([]);
    expect(feedback.settled()).toBe(true);
    dispose();
  });

  it("tells a spectator the round but not an activation", () => {
    const { feedback, update, dispose } = setup(settings_default, null);
    update([
      { round_started: { round: 2 } } as Event,
      { phase_started: { round: 2, phase: "movement" } },
      { activation_started: { player: 0 } },
    ]);
    expect(feedback.banners().map((banner) => banner.title)).toEqual(["Round 2"]);
    dispose();
  });

  it("floats the Damage dealt for a second at normal speed, and marks the Leading Model", () => {
    const video = { ...settings_default.video, game_speed_percent: 200 };
    const { feedback, update, dispose } = setup({ ...settings_default, video });
    const at = { x: 1, y: 2 };
    const units = [{ id: 1, models: [{ position: at, base: { circle: { radius: 63 } } }] }];
    update(null);
    update(
      [
        { leading_model_moved: { unit: 1, model: 0, path: [at], facing: 0 } },
        { damage_dealt: { unit: 1, amount: 4 } },
      ],
      { units } as unknown as GameView,
    );
    expect(feedback.marks().floats).toMatchObject([{ amount: 4, at, duration_ms: 500 }]);
    expect(feedback.marks().leaders.get(1)).toBe(0);
    feedback.clear();
    flush();
    expect(feedback.marks()).toEqual({ floats: [], leaders: new Map() });
    dispose();
  });
});

describe("speaking", () => {
  it("hears each batch once, with the view before, and none for a view alone or a jump", () => {
    const speak = vi.fn();
    const first = viewOf();
    const made = createRoot((dispose) => {
      const [view, setView] = createSignal(first);
      const feedback = createFeedback({
        view,
        content: () => ({ units: [] }) as unknown as ContentData,
        names: () => ["Mira", "Vex"],
        settings: () => settings_default,
        now_ms: () => 1000,
        seat: () => 0,
        speak,
      });
      return { feedback, setView, dispose };
    });
    flush();
    const next = viewOf();
    made.setView(next);
    made.feedback.received(events);
    flush();
    // A rejoin's view, and a replay that jumps: neither brings events.
    made.setView(viewOf());
    flush();
    made.feedback.clear();
    made.setView(viewOf());
    flush();
    expect(speak.mock.calls).toEqual([[events, next, first]]);
    made.dispose();
  });
});
