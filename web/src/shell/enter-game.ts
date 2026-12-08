import type { TableStarted } from "../gen/api";

/** Per tab: the last game this tab was sent into. */
const entered_game_key = "sc_entered_game";

/** Storage may be unavailable (private mode, quota): that reads as "not entered". */
export function enteredGame(): string | null {
  try {
    return sessionStorage.getItem(entered_game_key);
  } catch {
    return null;
  }
}

export function markEntered(game_id: number): void {
  try {
    sessionStorage.setItem(entered_game_key, String(game_id));
  } catch {
    // Not remembered: a replayed start may enter again.
  }
}

/**
 * Whether a table start sends this tab to its game. Not when it is already there (the host's own
 * navigation), nor when this tab was sent there before: a reconnect delivers one start twice (in
 * the snapshot and as `table_started`), and a reload soon after leaving must not bounce back.
 */
export function shouldEnterGame(
  started: TableStarted,
  pathname: string,
  entered_game: string | null,
): boolean {
  if (pathname === `/game/${started.game_id}`) return false;
  return entered_game !== String(started.game_id);
}
