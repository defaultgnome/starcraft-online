// What a game's `RoomStatus` means on screen: the clocks, the result, and the words for a refused
// command.
import type { HeldView } from "../data/game-channel";
import type { GameResult } from "../gen/api";
import type {
  Rejection,
  Result,
  ResultReason,
  RoomRefusal,
  RoomStatus,
  ServerMessageRejectReason,
} from "../gen/engine";

/**
 * Each seat's time left at `now_ms`; `null` with no clock. The server owns the clock: this only
 * counts the running one down from what it last said. `lost_at_ms` is when the connection was
 * last lost: a room heard before then stands still there.
 */
export function clockAt(
  held: Pick<HeldView, "room" | "received_at_ms">,
  now_ms: number,
  lost_at_ms: number | null = null,
): [number | null, number | null] {
  const { clock, result } = held.room;
  if (clock === null) return [null, null];
  const stale = lost_at_ms !== null && lost_at_ms >= held.received_at_ms;
  const passed_ms = Math.max((stale ? lost_at_ms : now_ms) - held.received_at_ms, 0);
  const left = (seat: 0 | 1) => {
    const remaining_ms = clock.remaining_ms[seat] ?? 0;
    const runs = result === null && clock.running === seat;
    return runs ? Math.max(remaining_ms - passed_ms, 0) : remaining_ms;
  };
  return [left(0), left(1)];
}

/** The score review's time left at `now_ms`, counted from what the server last said. */
export function reviewLeftMs(
  held: Pick<HeldView, "room" | "received_at_ms">,
  now_ms: number,
): number | null {
  const { review } = held.room;
  if (review === null) return null;
  return Math.max(review.remaining_ms - Math.max(now_ms - held.received_at_ms, 0), 0);
}

/** Whether the game goes on. `over`: the engine has ended it. */
export function takesCommands(room: RoomStatus, over: boolean): boolean {
  return !over && !room.closed && room.result === null;
}

export function canConcede(room: RoomStatus, over: boolean, seat: number | null): boolean {
  return seat !== null && takesCommands(room, over);
}

const result_reasons: Record<ResultReason, string> = {
  concede: "by concession",
  instant_win: "by an instant win",
  final_score: "on VP",
  time: "on time",
};

/** The result as the player in `seat` lived it; `null` for someone watching. */
export function outcomeOf(result: Result, seat: number | null): GameResult | null {
  if (seat === null) return null;
  if (result.winner === null) return "draw";
  return result.winner === seat ? "win" : "loss";
}

export function resultLine(result: Result, names: [string, string]): string {
  if (result.winner === null) return "The game is a draw.";
  return `${names[result.winner]} wins ${result_reasons[result.reason]}.`;
}

const room_refusals: Record<RoomRefusal, string> = {
  not_seated: "You are not playing this game.",
  result_recorded: "The game has its result.",
  not_allowed: "That is not allowed now.",
  game_too_long: "This game is too long to take more commands.",
  score_review: "Both players are looking at the scoring.",
  unavailable: "The game could not take that. Try again.",
};

const engine_rejections: Record<Rejection, string> = {
  no_decision_pending: "Nothing is waiting for a decision.",
  not_your_decision: "This decision is your opponent's.",
  command_retired: "That command is no longer used. Reload the page.",
  wrong_decision: "That does not answer the current decision.",
  unit_not_found: "That Unit is not in the game.",
  unit_not_yours: "That Unit is not yours.",
  already_activated: "That Unit has already been activated.",
  not_eligible_now: "That Unit cannot be activated now.",
  unit_in_reserves: "That Unit is still in Reserves.",
  unit_engaged: "That Unit is Engaged.",
  unit_not_engaged: "That Unit is not Engaged.",
  not_enough_supply: "There is not enough Supply.",
  path_blocked: "The path is blocked.",
  path_too_long: "That path is longer than the Unit can move.",
  end_illegal: "A model cannot end there.",
  not_in_coherency: "The Unit would be out of Coherency.",
  charge_priority: "A Charge sets Models in Base-to-Base contact first, then Engagement Range.",
  deploy_refused: "The Unit cannot be deployed there.",
  in_zone_of_influence: "That is inside an enemy Zone of Influence.",
  target_illegal: "That target is not allowed.",
  target_out_of_range: "The target is out of range.",
  target_not_visible: "The target is not visible.",
  weapon_wrong_phase: "That weapon cannot be used in this phase.",
  weapon_already_fired: "That weapon has already fired.",
  weapon_needs_siege_mode: "That weapon needs Siege Mode.",
  template_not_supported: "Flamer Template weapons are not built yet.",
  template_misplaced: "The template must cover as much of the target base as it can.",
  charge_targets_illegal: "Those charge targets are not allowed.",
  ability_wrong_phase: "That ability cannot be used in this phase.",
  ability_used_up: "That ability is used up.",
  ability_not_implemented: "That ability is not built yet.",
  cost_unpaid: "The cost is not paid.",
  payment_illegal: "That payment is not allowed.",
  reaction_used: "The reaction has already been used.",
  casualty_illegal: "Those casualties are not allowed.",
  waypoints_too_many: "That path has too many waypoints.",
  pass_not_allowed: "You cannot pass now.",
  game_over: "The game is over.",
  too_many_tokens: "There are too many tokens in play.",
  board_full: "There is no room left on the Battlefield.",
};

export function rejectionMessage(reason: ServerMessageRejectReason): string {
  return "room" in reason ? room_refusals[reason.room] : engine_rejections[reason.engine];
}
