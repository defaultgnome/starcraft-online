/** Every query key, so queries, mutations and the lobby socket agree. */
export const keys = {
  me: ["me"],
  health: ["health"],
  content: ["content"],
  lists: ["lists"],
  tables: ["tables"],
  table: (id: number) => ["tables", id] as const,
  profile: (user_id: number) => ["profile", user_id] as const,
  history: (user_id: number) => ["history", user_id] as const,
  leaderboard: ["leaderboard"],
} as const;
