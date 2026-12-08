// What the screen shows of what just happened: the dice tray, the event line and the glide.
import { createEffect, createMemo, createSignal } from "solid-js";
import type { Settings } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { type Glide, glideMs } from "../board/glide";
import { addRolls, advance, empty_tray, rollMs, rolling, settle, type Tray } from "./dice-timing";
import { linesWith } from "./event-line";
import { rollsOf } from "./rolls";

/** How often the tray's faces change and its time is checked. */
const tray_tick_ms = 80;

export interface FeedbackOptions {
  view: () => GameView;
  content: () => ContentData;
  names: () => [string, string];
  settings: () => Settings;
  /** The clock the board paints by. */
  now_ms: () => number;
}

export type Feedback = ReturnType<typeof createFeedback>;

export function createFeedback(options: FeedbackOptions) {
  const dice = createDice(options);
  const [lines, setLines] = createSignal<string[]>([]);
  const [glide, setGlide] = createSignal<Glide | null>(null);
  // Held until their view is shown: the channel hands over the view first, in the same tick.
  let waiting: Event[] = [];
  const shown = createMemo(() => options.view());
  createEffect(
    () => shown(),
    (view, previous) => {
      const events = waiting;
      waiting = [];
      // A view with no events is a new subscription: nothing happened that could be shown.
      setGlide(previous === undefined ? null : glideFor(options, previous, events));
      if (events.length === 0) return;
      dice.add(events);
      const telling = { view, content: options.content(), names: options.names() };
      setLines((kept) => linesWith(kept, events, telling));
    },
  );
  return {
    received(events: Event[]) {
      waiting = [...waiting, ...events];
    },
    tray: dice.tray,
    tick: dice.tick,
    tumbling: dice.tumbling,
    settle: dice.settle,
    line: (): string | null => lines().at(-1) ?? null,
    glide,
  };
}

function glideFor(options: FeedbackOptions, from: GameView, events: Event[]): Glide | null {
  const duration_ms = glideMs(options.settings());
  if (events.length === 0 || duration_ms === 0) return null;
  return { from, started_ms: options.now_ms(), duration_ms };
}

/** The tray and the timer that moves it along. */
function createDice(options: FeedbackOptions) {
  const [tray, setTray] = createSignal<Tray>(empty_tray);
  const [tick, setTick] = createSignal(0);
  const roll_ms = () => rollMs(options.settings().video.game_speed_percent);
  const busy = createMemo(() => tray().queue.length > 0 || tray().settled.length > 0);
  createEffect(
    () => busy(),
    (on) => {
      if (!on) return;
      const timer = setInterval(() => {
        setTick((count) => count + 1);
        setTray((held) => advance(held, options.now_ms(), roll_ms()));
      }, tray_tick_ms);
      return () => clearInterval(timer);
    },
  );
  return {
    tray,
    tick,
    /** The first queued roll's faces are not to be read yet. */
    tumbling: () => {
      tick();
      return rolling(tray(), options.now_ms(), roll_ms());
    },
    add(events: Event[]) {
      const { gameplay, reduced_motion } = options.settings();
      if (!gameplay.show_dice_rolls) return;
      const instant = gameplay.instant_dice || reduced_motion;
      const now_ms = options.now_ms();
      setTray((held) => addRolls(held, rollsOf(events), now_ms, instant));
    },
    settle: () => void setTray((held) => settle(held, options.now_ms())),
  };
}
