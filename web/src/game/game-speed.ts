// The "game speed" setting, applied to anything that takes time on screen.

/** How long what takes `normal_ms` at 100% takes at the player's speed. */
export function atGameSpeed(normal_ms: number, game_speed_percent: number): number {
  return (normal_ms * 100) / game_speed_percent;
}
