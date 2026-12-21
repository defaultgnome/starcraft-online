// "Back to your game": the way into the live game from any other page.
import { useLocation } from "@solidjs/router";
import { createEffect, Show } from "solid-js";
import { useActiveGame } from "../data/queries";
import { useSession } from "../data/session";
import { paths } from "../router";
import { activeGameToOffer } from "./active-game";
import { BackBanner } from "./BackBanner";

export function ActiveGameBanner() {
  const location = useLocation();
  const session = useSession();
  const active = useActiveGame(() => session.user() !== null);
  // The shell outlives every page, so nothing else would ask again: a game may have started or
  // ended since.
  createEffect(
    () => location.pathname,
    () => {
      if (session.user() !== null) void active.refetch();
    },
  );
  // A failed read offers nothing: the next page asks again.
  const game = () => {
    if (session.user() === null || active.isPending || active.isError) return null;
    return activeGameToOffer(active.data?.game_id, location.pathname);
  };
  return (
    <Show when={game()}>
      {(id) => (
        <BackBanner
          notice="You have a game in progress."
          href={paths.game(id())()}
          action="Back to your game"
        />
      )}
    </Show>
  );
}
