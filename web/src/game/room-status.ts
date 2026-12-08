// What a game's `RoomStatus` means on screen: the clocks, the play-on offer, the result, and
// the words for a refused command.
import type { GameState } from "../data/game-channel";
import type {
  Result,
  ResultReason,
  RoomRefusal,
  RoomStatus,
  ServerMessageRejectReason,
} from "../gen/engine";

/**
 * Each seat's time left at `now_ms`; `null` with no clock. The server owns the clock: this only
 * counts the running one down from what it last said.
 */
export function clockAt(
  state: Pick<GameState, "room" | "received_at_ms">,
  now_ms: number,
): [number | null, number | null] {
  const { clock, result } = state.room;
  if (clock === null) return [null, null];
  const passed_ms = Math.max(now_ms - state.received_at_ms, 0);
  const left = (seat: 0 | 1) => {
    const remaining_ms = clock.remaining_ms[seat] ?? 0;
    const runs = result === null && clock.running === seat;
    return runs ? Math.max(remaining_ms - passed_ms, 0) : remaining_ms;
  };
  return [left(0), left(1)];
}

/** `waiting`: this seat has agreed. `opponent_waits`: only the other one has. */
export type PlayOnOffer = "offer" | "opponent_waits" | "waiting";

/** After a loss on time both seats may agree to play on untimed. `null`: nothing to offer. */
export function playOnOffer(room: RoomStatus, seat: number | null): PlayOnOffer | null {
  if (seat === null || room.untimed || room.result?.reason !== "time") return null;
  if (room.play_on[seat]) return "waiting";
  return room.play_on[1 - seat] ? "opponent_waits" : "offer";
}

const result_reasons: Record<ResultReason, string> = {
  concede: "by concession",
  instant_win: "by an instant win",
  final_score: "on points",
  time: "on time",
};

export function resultLine(result: Result, names: [string, string]): string {
  if (result.winner === null) return "The game is a draw.";
  return `${names[result.winner]} wins ${result_reasons[result.reason]}.`;
}

const room_refusals: Record<RoomRefusal, string> = {
  not_seated: "You are not playing this game.",
  result_recorded: "The game has its result.",
  not_allowed: "That is not allowed now.",
  game_too_long: "This game is too long to take more commands.",
  unavailable: "The game could not take that. Try again.",
};

export function rejectionMessage(reason: ServerMessageRejectReason): string {
  if ("room" in reason) return room_refusals[reason.room];
  // The engine's codes read as words.
  return `Not allowed: ${reason.engine.replaceAll("_", " ")}.`;
}
