/** What the banner says: a game that is `finished` yet offered was lost on time (play-on). */
export function activeGameNotice(status: string | undefined): string {
  return status === "finished"
    ? "You lost a game on time; you can still play on."
    : "You have a game in progress.";
}

/** The game to offer a way back to from `pathname`, or `null` for none. */
export function activeGameToOffer(
  game_id: number | null | undefined,
  pathname: string,
): number | null {
  if (game_id === null || game_id === undefined) return null;
  return pathname === `/game/${game_id}` ? null : game_id;
}
