import { createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it } from "vitest";
import { settings_default } from "../../data/settings-schema";
import type { Settings } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { createFeedback } from "./feedback";

const viewOf = () => ({ units: [] }) as unknown as GameView;
const events: Event[] = [
  { dice_rolled: { results: [6], player: 0, purpose: "hit", target_number: 4 } },
  { player_passed: { player: 1 } },
];

function setup(settings: Settings = settings_default) {
  const first = viewOf();
  const made = createRoot((dispose) => {
    const [view, setView] = createSignal(first);
    const feedback = createFeedback({
      view,
      content: () => ({ units: [] }) as unknown as ContentData,
      names: () => ["Mira", "Vex"],
      settings: () => settings,
      now_ms: () => 1000,
      seat: () => 0,
    });
    return { feedback, setView, dispose };
  });
  flush();
  /** As the channel does it: the view first, then its events. */
  const update = (told: Event[] | null) => {
    made.setView(viewOf());
    if (told !== null) made.feedback.received(told);
    flush();
  };
  return { ...made, first, update };
}

describe("createFeedback", () => {
  it("queues the rolls, says the last line and glides from the view before", () => {
    const { feedback, first, update, dispose } = setup();
    update(events);
    expect(feedback.tray().queue).toHaveLength(1);
    expect(feedback.line()).toBe("Vex passed.");
    expect(feedback.glide()).toEqual({ from: first, started_ms: 1000, duration_ms: 300 });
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
    expect(feedback.line()).toBe("Mira, Hit Roll.");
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

  it("keeps the last 3 lines in the feed", () => {
    const { feedback, update, dispose } = setup();
    update([1, 2, 3, 4].map((player) => ({ player_passed: { player: player % 2 } })));
    expect(feedback.feed()).toHaveLength(3);
    dispose();
  });

  it("announces a round and your activation", () => {
    const { feedback, update, dispose } = setup();
    update([
      { round_started: { round: 2 } } as Event,
      { phase_started: { round: 2, phase: "movement" } },
      { activation_started: { player: 0 } },
    ]);
    expect(feedback.banners().map((banner) => banner.title)).toEqual([
      "Round 2",
      "Your activation",
    ]);
    dispose();
  });
});
