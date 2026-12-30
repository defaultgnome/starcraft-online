// What the screen shows of what just happened: the dice tray, the event line, the glide and the
// Damage on the board.
import { createEffect, createMemo, createSignal, onCleanup, untrack } from "solid-js";
import type { Settings } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { floatsAfter, leadersAfter, type Marks, no_marks } from "../board/damage";
import { type Glide, glideMs, pairedModels } from "../board/glide";
import { atGameSpeed } from "../game-speed";
import { type Banner, bannersOf } from "./banner";
import {
  addRolls,
  advance,
  diceShown,
  empty_tray,
  rollMs,
  rolling,
  settle,
  type Tray,
} from "./dice-timing";
import { linesWith, type Telling } from "./event-line";
import { reportOnce } from "./report-once";
import { rollsOf } from "./rolls";

/** How often the tray's faces change and its time is checked. */
const tray_tick_ms = 80;
/** How long a line stays in the feed. */
const feed_ms = 6000;
const feed_lines = 3;
/** A line fades out over this long before it goes. */
const feed_fade_ms = 400;
const feed_tick_ms = 100;
/** A Damage number floats this long at 100% game speed. */
const float_ms = 1000;
/** Soft limit on banners waiting their turn: the oldest give way. */
export const banners_queued_max = 8;

const reportBannersFull = reportOnce(
  `Banners: over ${banners_queued_max} waiting, the oldest give way.`,
);

export interface FeedbackOptions {
  view: () => GameView;
  content: () => ContentData;
  names: () => [string, string];
  settings: () => Settings;
  /** The clock the board paints by. */
  now_ms: () => number;
  /** Whose activation is "Your activation"; `null` for a spectator. */
  seat: () => number | null;
  /**
   * The score review is open: news from the next `round_started` on waits until it closes;
   * what comes before is told now.
   */
  held?: () => boolean;
  /** Hears each batch of events as it is told: the Units' voices. */
  speak?: (events: Event[], view: GameView, from: GameView | undefined) => void;
}

export interface FeedLine {
  id: number;
  text: string;
  until_ms: number;
}

export interface ShownBanner extends Banner {
  id: number;
}

export type Feedback = ReturnType<typeof createFeedback>;

export function createFeedback(options: FeedbackOptions) {
  const dice = createDice(options);
  const feed = createFeed(options);
  const banners = createBanners();
  const marks = createMarks(options);
  // Held until their view is shown: the channel hands over the view first, in the same tick.
  let waiting: Event[] = [];
  // A `room` message publishes the same view again: that must not cut a running glide.
  const shown = createMemo(() => options.view());
  // A memo, so the board gets the view and its glide in the same flush.
  const arrival = createMemo((previous: Arrival | undefined) => {
    const view = shown();
    const events = waiting;
    waiting = [];
    return untrack(() => arrivalOf(options, view, events, previous?.view));
  });
  const uncovered = tellWhenUncovered(options, arrival, (one) => {
    const { events, telling, settings } = one;
    marks.add(one);
    options.speak?.(events, telling.view, one.from);
    dice.add(events, settings);
    feed.add(linesWith([], events, telling));
    const seat = options.seat();
    const { view, content, names } = telling;
    const { effects, game_speed_percent } = settings.video;
    banners.show(bannersOf(events, { view, content, names, seat, effects, game_speed_percent }));
  });
  const settled = () => uncovered.told() && !banners.announcing();
  return {
    received(events: Event[]) {
      waiting = [...waiting, ...events];
    },
    /** Forgets what was told: a replay that steps back or jumps. */
    clear() {
      waiting = [];
      uncovered.forget();
      dice.clear();
      feed.clear();
      banners.clear();
      marks.clear();
    },
    tray: dice.tray,
    tick: dice.tick,
    tumbling: dice.tumbling,
    settle: dice.settle,
    banners: banners.shown,
    announcingBig: banners.announcingBig,
    /** Everything arrived is told and no banner is up or waits: the score table's gate. */
    settled,
    /** Also nothing kept for after the review: the decision UI's gate. */
    ready: () => settled() && !uncovered.keeping(),
    /** Shows banners made elsewhere: the fixture page's sample. */
    announce: banners.show,
    feed: feed.lines,
    fading: feed.fading,
    glide: (): Glide | null => arrival().glide,
    marks: marks.shown,
  };
}

/**
 * Tells each arrival, or keeps the news from the next Round on while `held`. Returns whether all
 * that arrived is told, whether anything is kept, and a function that forgets the kept.
 */
function tellWhenUncovered(
  options: FeedbackOptions,
  arrival: () => Arrival,
  tell: (one: Arrival) => void,
) {
  // Bounded by the score review: the room takes no further command while it is open.
  let kept: Arrival[] = [];
  let seen: Arrival | undefined;
  const [told, setTold] = createSignal<Arrival | undefined>(undefined);
  const [keeping, setKeeping] = createSignal(false);
  createEffect(
    () => [arrival(), options.held?.() === true] as const,
    ([next, held]) => {
      // Decided first, and the gates set before any `tell`: a throw there must not leave them shut.
      const now: Arrival[] = [];
      if (!held) {
        now.push(...kept);
        kept = [];
      }
      if (next !== seen) {
        seen = next;
        // While the review is open, the next Round's news waits for it to close.
        const at = held ? roundStartAt(next, kept) : -1;
        now.push(at < 0 ? next : { ...next, events: next.events.slice(0, at) });
        if (at >= 0) kept.push({ ...next, events: next.events.slice(at) });
      }
      setKeeping(kept.length > 0);
      setTold(next);
      // What the screen shows is only cosmetic: a throw must not stop the game going on.
      for (const one of now) {
        if (one.events.length === 0) continue;
        try {
          tell(one);
        } catch (cause) {
          console.error("Feedback could not tell what happened:", cause);
        }
      }
    },
  );
  return {
    forget() {
      kept = [];
      setKeeping(false);
    },
    /**
     * What arrived has been told; false in the flush a view lands in. A view with no events (a
     * reconnect) has nothing to tell, so it never shuts the gates.
     */
    told: () => told() === arrival() || arrival().events.length === 0,
    keeping,
  };
}

/** Where the news goes to the kept: all of it if some is kept, else from the next Round on. */
function roundStartAt(next: Arrival, kept: Arrival[]): number {
  if (kept.length > 0) return 0;
  return next.events.findIndex((event) => "round_started" in event);
}

/** The banner on show, taken down after its own time. All take turns: one at a time. */
function createBanners() {
  const [shown, setShown] = createSignal<ShownBanner[]>([]);
  const timers = new Set<ReturnType<typeof setTimeout>>();
  let next = 0;
  // Mirrors `shown`, which only changes at the next flush.
  let up = false;
  let waiting: ShownBanner[] = [];
  const put = (one: ShownBanner) => {
    up = true;
    setShown([one]);
    const timer = setTimeout(() => {
      timers.delete(timer);
      const after = waiting.shift();
      up = after !== undefined;
      // One write, so `shown` is never empty while one waits.
      setShown(after ? [after] : []);
      if (after) put(after);
    }, one.ms);
    timers.add(timer);
  };
  const stop = () => {
    for (const timer of timers) clearTimeout(timer);
    timers.clear();
    waiting = [];
    up = false;
  };
  const dropLapsed = () => {
    waiting = waiting.filter((one) => !one.lapses);
  };
  onCleanup(stop);
  return {
    shown,
    /** A banner is up; while one is, any other waits its turn. Idle is `!announcing()`. */
    announcing: () => shown().length > 0,
    /** A big banner is up or waits: what a replay's steps wait for. */
    announcingBig: () => [...shown(), ...waiting].some((one) => one.kind === "big"),
    clear() {
      stop();
      setShown([]);
    },
    /** Each call is news: what waits and is stale by now goes. */
    show(made: Banner[]) {
      dropLapsed();
      for (const banner of made) {
        const one = { ...banner, id: next++ };
        if (!up) {
          put(one);
          continue;
        }
        // A big one overtakes a waiting "Your activation".
        if (one.kind === "big") dropLapsed();
        waiting.push(one);
        if (waiting.length > banners_queued_max) {
          waiting.shift();
          reportBannersFull();
        }
      }
    },
  };
}

/** The last few lines, each gone after a while. */
function createFeed(options: FeedbackOptions) {
  const [lines, setLines] = createSignal<FeedLine[]>([]);
  const [fading, setFading] = createSignal<readonly number[]>([]);
  let next = 0;
  createEffect(
    () => lines().length > 0,
    (any) => {
      if (!any) return;
      const timer = setInterval(() => {
        const now_ms = options.now_ms();
        setLines((kept) => kept.filter((line) => line.until_ms > now_ms));
        const going = lines()
          .filter((line) => line.until_ms - now_ms <= feed_fade_ms)
          .map((line) => line.id);
        if (going.join() !== fading().join()) setFading(going);
      }, feed_tick_ms);
      return () => clearInterval(timer);
    },
  );
  return {
    lines,
    /** The ids of the lines on their way out. */
    fading,
    clear() {
      setLines([]);
      setFading([]);
    },
    add(told: string[]) {
      const lasts_ms = atGameSpeed(feed_ms, options.settings().video.game_speed_percent);
      const until_ms = options.now_ms() + lasts_ms;
      const made = told.map((text) => ({ id: next++, text, until_ms }));
      setLines((kept) => [...kept, ...made].slice(-feed_lines));
    },
  };
}

/** The Damage numbers in the air, and whose Model stands for each Unit's Damage. */
function createMarks(options: FeedbackOptions) {
  const [shown, setShown] = createSignal<Marks>(no_marks);
  return {
    shown,
    clear: () => void setShown(no_marks),
    add({ events, telling: { view }, from, settings }: Arrival) {
      // A view with no events before it is a new subscription: nothing to float.
      if (from === undefined) return;
      const duration_ms = atGameSpeed(float_ms, settings.video.game_speed_percent);
      const now_ms = options.now_ms();
      setShown((held) => {
        const leaders = leadersAfter(held.leaders, events);
        const told = { view, from, leaders, now_ms, duration_ms };
        return { leaders, floats: floatsAfter(held.floats, events, told) };
      });
    },
  };
}

/** A view as it arrived, with what came with it. */
interface Arrival {
  view: GameView;
  /** The view before; undefined for the first one. */
  from: GameView | undefined;
  events: Event[];
  telling: Telling;
  settings: Settings;
  glide: Glide | null;
}

function arrivalOf(
  options: FeedbackOptions,
  view: GameView,
  events: Event[],
  from: GameView | undefined,
): Arrival {
  const settings = options.settings();
  const { gameplay } = settings;
  const faces_hidden = diceShown(gameplay) && !instantDice(settings);
  const telling = { view, content: options.content(), names: options.names(), faces_hidden };
  // A view with no events is a new subscription: nothing happened that could be shown.
  const glide = from === undefined ? null : glideFor(options, from, view, events);
  return { view, from, events, telling, settings, glide };
}

function glideFor(
  options: FeedbackOptions,
  from: GameView,
  view: GameView,
  events: Event[],
): Glide | null {
  const duration_ms = glideMs(options.settings());
  if (events.length === 0 || duration_ms === 0) return null;
  const paired = pairedModels(from, view, events);
  return { from: paired, started_ms: options.now_ms(), duration_ms };
}

function instantDice({ gameplay, reduced_motion }: Settings): boolean {
  return gameplay.instant_dice || reduced_motion;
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
        const { dice_hold_ms } = options.settings().gameplay;
        setTray((held) => advance(held, options.now_ms(), roll_ms(), dice_hold_ms));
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
    add(events: Event[], settings: Settings) {
      if (!diceShown(settings.gameplay)) return;
      const instant = instantDice(settings);
      const now_ms = options.now_ms();
      setTray((held) => addRolls(held, rollsOf(events), now_ms, instant));
    },
    settle: () => void setTray((held) => settle(held, options.now_ms())),
    clear: () => void setTray(empty_tray),
  };
}
