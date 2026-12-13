/** Every query key, so queries, mutations and the lobby socket agree. */
export const keys = {
  me: ["me"],
  health: ["health"],
  /** Content Data differs per Rules Version, so each version has its own entry. */
  content: (rules_version: string) => ["content", rules_version] as const,
  lists: ["lists"],
  tables: ["tables"],
  active_game: ["active-game"],
  /** Every game's info, for invalidation: a game's status changes. */
  games: ["game"],
  game: (game_id: number) => ["game", game_id] as const,
  replay: (game_id: number) => ["replay", game_id] as const,
  /** Every user's, for invalidation. */
  profiles: ["profile"],
  histories: ["history"],
  profile: (user_id: number | null) => ["profile", user_id] as const,
  history: (user_id: number | null) => ["history", user_id] as const,
  leaderboard: ["leaderboard"],
  /** The rules engine (engine.wasm): one per page load, the same for every user. */
  engine: ["engine"],
} as const;
