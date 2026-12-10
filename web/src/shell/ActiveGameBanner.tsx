// "Back to your game": the way into the live game from any other page.
import { useLocation } from "@solidjs/router";
import { createEffect, Show } from "solid-js";
import { useActiveGame, useGameInfo } from "../data/queries";
import { useSession } from "../data/session";
import { paths } from "../router";
import { activeGameNotice, activeGameToOffer } from "./active-game";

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
  return <Show when={game()}>{(id) => <Notice game_id={id()} />}</Show>;
}

function Notice(props: { game_id: number }) {
  const info = useGameInfo(() => props.game_id);
  return (
    <p class="st-ok bg-bg1 border-eok border-b py-2 text-center text-sm">
      {activeGameNotice(info.data?.status)}{" "}
      <a class="font-semibold underline" href={paths.game(props.game_id)}>
        Back to your game
      </a>
    </p>
  );
}
