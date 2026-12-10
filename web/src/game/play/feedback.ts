// What the screen shows of what just happened: the dice tray, the event line and the glide.
import { createEffect, createMemo, createSignal, onCleanup, untrack } from "solid-js";
import type { Settings } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { type Glide, glideMs } from "../board/glide";
import { atGameSpeed } from "../game-speed";
import { type Banner, bannersOf } from "./banner";
import { addRolls, advance, empty_tray, rollMs, rolling, settle, type Tray } from "./dice-timing";
import { linesWith, type Telling } from "./event-line";
import { rollsOf } from "./rolls";

/** How often the tray's faces change and its time is checked. */
const tray_tick_ms = 80;
/** How long a line stays in the feed, and how long it lingers after the pointer leaves. */
const feed_ms = 6000;
const feed_after_hold_ms = 2000;
const feed_lines = 3;
/** A line fades out over this long before it goes. */
const feed_fade_ms = 400;
const feed_tick_ms = 100;

export interface FeedbackOptions {
  view: () => GameView;
  content: () => ContentData;
  names: () => [string, string];
  settings: () => Settings;
  /** The clock the board paints by. */
  now_ms: () => number;
  /** Whose activation is "Your activation"; `null` for a spectator. */
  seat: () => number | null;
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
  createEffect(
    () => arrival(),
    ({ events, telling, settings }) => {
      if (events.length === 0) return;
      dice.add(events, settings);
      feed.add(linesWith([], events, telling));
      const seat = options.seat();
      const { view, content, names } = telling;
      const { effects, game_speed_percent } = settings.video;
      banners.show(bannersOf(events, { view, content, names, seat, effects, game_speed_percent }));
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
    banners: banners.shown,
    /** Shows banners made elsewhere: the fixture page's sample. */
    announce: banners.show,
    feed: feed.lines,
    holdFeed: feed.hold,
    fading: feed.fading,
    glide: (): Glide | null => arrival().glide,
  };
}

/** The banners on show, each taken down after its own time. */
function createBanners() {
  const [shown, setShown] = createSignal<ShownBanner[]>([]);
  const timers = new Set<ReturnType<typeof setTimeout>>();
  let next = 0;
  onCleanup(() => {
    for (const timer of timers) clearTimeout(timer);
  });
  return {
    shown,
    show(made: Banner[]) {
      for (const banner of made) {
        const one = { ...banner, id: next++ };
        setShown((held) => [...held, one]);
        const timer = setTimeout(() => {
          timers.delete(timer);
          setShown((held) => held.filter((other) => other.id !== one.id));
        }, banner.ms);
        timers.add(timer);
      }
    },
  };
}

/** The last few lines, each gone after a while; kept while the pointer is over them. */
function createFeed(options: FeedbackOptions) {
  const [lines, setLines] = createSignal<FeedLine[]>([]);
  const [fading, setFading] = createSignal<readonly number[]>([]);
  let held = false;
  let next = 0;
  createEffect(
    () => lines().length > 0,
    (any) => {
      if (!any) return;
      const timer = setInterval(() => {
        if (held) return;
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
    add(told: string[]) {
      const lasts_ms = atGameSpeed(feed_ms, options.settings().video.game_speed_percent);
      const until_ms = options.now_ms() + lasts_ms;
      const made = told.map((text) => ({ id: next++, text, until_ms }));
      setLines((kept) => [...kept, ...made].slice(-feed_lines));
    },
    hold(on: boolean) {
      held = on;
      setFading([]);
      if (on) return;
      const until_ms = options.now_ms() + feed_after_hold_ms;
      setLines((kept) =>
        kept.map((line) => ({ ...line, until_ms: Math.max(line.until_ms, until_ms) })),
      );
    },
  };
}

/** A view as it arrived, with what came with it. */
interface Arrival {
  view: GameView;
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
  const faces_hidden = gameplay.show_dice_rolls && !instantDice(settings);
  const telling = { view, content: options.content(), names: options.names(), faces_hidden };
  // A view with no events is a new subscription: nothing happened that could be shown.
  const glide = from === undefined ? null : glideFor(options, from, events);
  return { view, events, telling, settings, glide };
}

function glideFor(options: FeedbackOptions, from: GameView, events: Event[]): Glide | null {
  const duration_ms = glideMs(options.settings());
  if (events.length === 0 || duration_ms === 0) return null;
  return { from, started_ms: options.now_ms(), duration_ms };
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
    add(events: Event[], settings: Settings) {
      if (!settings.gameplay.show_dice_rolls) return;
      const instant = instantDice(settings);
      const now_ms = options.now_ms();
      setTray((held) => addRolls(held, rollsOf(events), now_ms, instant));
    },
    settle: () => void setTray((held) => settle(held, options.now_ms())),
  };
}
