// "Back to your game" / "Back to your table": the way back from other pages.
import { useLocation } from "@solidjs/router";
import { createEffect, Show } from "solid-js";
import { useActiveGame, useGameInfo } from "../data/queries";
import { useSession } from "../data/session";
import { paths } from "../router";
import { activeGameNotice, activeGameToOffer } from "./active-game";
import { offersTableOn } from "./my-table";
import { useMyTable } from "./use-my-table";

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

export function TableBanner() {
  const location = useLocation();
  const table = useMyTable();
  return (
    <Show when={offersTableOn(location.pathname) && table()}>
      <BackBanner
        notice="You are at a table."
        href={paths.play.table()}
        action="Back to your table"
      />
    </Show>
  );
}

function Notice(props: { game_id: number }) {
  const info = useGameInfo(() => props.game_id);
  return (
    <BackBanner
      notice={activeGameNotice(info.data?.status)}
      href={paths.game(props.game_id)()}
      action="Back to your game"
    />
  );
}

function BackBanner(props: { notice: string; href: string; action: string }) {
  return (
    <p class="st-ok bg-bg1 border-eok border-b py-2 text-center text-sm">
      {props.notice}{" "}
      <a class="font-semibold underline" href={props.href}>
        {props.action}
      </a>
    </p>
  );
}
