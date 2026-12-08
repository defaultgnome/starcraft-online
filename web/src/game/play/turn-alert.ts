// H8: how a background tab says it is your turn.
export interface TurnAlert {
  title_prefix: string | null;
  favicon: "turn" | "normal";
  sound: boolean;
}

export function turnAlert(now: { hidden: boolean; yours: boolean; was_yours: boolean }): TurnAlert {
  const away = now.hidden && now.yours;
  return {
    title_prefix: away ? "Your turn" : null,
    favicon: away ? "turn" : "normal",
    sound: away && !now.was_yours,
  };
}
