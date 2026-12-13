// The dice tray over time: which roll is tumbling, which are settled. Pure.
import type { SettingsGameplay } from "../../gen/api";
import { atGameSpeed } from "../game-speed";
import { reportOnce } from "./report-once";
import type { Roll } from "./rolls";

/** One roll's tumble at 100% game speed. Soft. */
const roll_ms_normal = 700;
/** Soft limit on rolls waiting, and on settled ones shown: the oldest give way. */
export const rolls_queued_max = 32;

const reportFull = reportOnce(`Dice tray: over ${rolls_queued_max} rolls, the oldest give way.`);

export interface Tray {
  /** Showing their real faces. */
  settled: Roll[];
  /** The first one is tumbling or held; the rest wait. */
  queue: Roll[];
  /** When the head of the queue began, or the settled rolls were last added to. */
  since_ms: number;
}

export const empty_tray: Tray = { settled: [], queue: [], since_ms: 0 };

export function rollMs(game_speed_percent: number): number {
  return atGameSpeed(roll_ms_normal, game_speed_percent);
}

/** Both settings can turn the dice off: the checkbox, or a time of 0. */
export function diceShown({ show_dice_rolls, dice_hold_ms }: SettingsGameplay): boolean {
  return show_dice_rolls && dice_hold_ms > 0;
}

export function addRolls(tray: Tray, rolls: Roll[], now_ms: number, instant: boolean): Tray {
  if (rolls.length === 0) return tray;
  if (instant) return settle({ ...tray, queue: [...tray.queue, ...rolls] }, now_ms);
  const queue = [...tray.queue, ...rolls];
  const over = Math.max(queue.length - rolls_queued_max, 0);
  if (over > 0) reportFull();
  // A new batch on a resting tray starts clean.
  const kept = tray.queue.length === 0 ? [] : tray.settled;
  return {
    settled: newest([...kept, ...queue.slice(0, over)]),
    queue: queue.slice(over),
    since_ms: tray.queue.length === 0 || over > 0 ? now_ms : tray.since_ms,
  };
}

/** Everything queued shows its faces now (H3). */
export function settle(tray: Tray, now_ms: number): Tray {
  if (tray.queue.length === 0) return tray;
  return { settled: newest([...tray.settled, ...tray.queue]), queue: [], since_ms: now_ms };
}

export function rolling(tray: Tray, now_ms: number, roll_ms: number): boolean {
  return tray.queue.length > 0 && now_ms - tray.since_ms < roll_ms;
}

/**
 * The tray at `now_ms`; the same object while nothing changes. `hold_ms`: how long real faces
 * stay before the next roll, or before the tray leaves.
 */
export function advance(tray: Tray, now_ms: number, roll_ms: number, hold_ms: number): Tray {
  const [head, ...waiting] = tray.queue;
  const stays_ms = head === undefined ? hold_ms : roll_ms + hold_ms;
  if (now_ms - tray.since_ms < stays_ms) return tray;
  if (head === undefined || waiting.length === 0) return empty_tray;
  return { settled: newest([...tray.settled, head]), queue: waiting, since_ms: now_ms };
}

function newest(rolls: Roll[]): Roll[] {
  if (rolls.length > rolls_queued_max) reportFull();
  return rolls.slice(-rolls_queued_max);
}
