/** The game to offer a way back to from `pathname`, or `null` for none. */
export function activeGameToOffer(
  game_id: number | null | undefined,
  pathname: string,
): number | null {
  if (game_id === null || game_id === undefined) return null;
  return pathname === `/game/${game_id}` ? null : game_id;
}
