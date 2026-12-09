// When the result screen is up: it opens itself once the result is due, and can be reopened.
import { useQueryClient } from "@tanstack/solid-query";
import { createEffect, createSignal } from "solid-js";
import { keys } from "../data/keys";
import type { RoomStatus } from "../gen/engine";
import { resultScreenDue } from "./room-status";

// What a finished game changes elsewhere: it left the live games and joined the finished ones.
const stale_after_a_game = [
  keys.active_game,
  keys.games,
  keys.histories,
  keys.profiles,
  keys.leaderboard,
];

export function useResultScreen(room: () => RoomStatus, over: () => boolean) {
  const client = useQueryClient();
  const [open, setOpen] = createSignal(false);
  createEffect(
    () => resultScreenDue(room(), over()),
    (due) => {
      setOpen(due);
      if (!due) return;
      for (const key of stale_after_a_game) void client.invalidateQueries({ queryKey: key });
    },
  );
  return { open, show: () => void setOpen(true), close: () => void setOpen(false) };
}
