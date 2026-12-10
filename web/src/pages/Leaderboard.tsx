import { For, Show } from "solid-js";
import { hasProfile } from "./profile/has-profile";
import { Async } from "../data/Async";
import { useLeaderboard } from "../data/queries";
import { useSession } from "../data/session";
import type { LeaderboardEntry } from "../gen/api";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Avatar } from "../ui/Avatar";
import { Panel } from "../ui/Panel";
import { EmptyState } from "../ui/states";

// One ladder: the API does not split the leaderboard by Engagement Scale.
export default function Leaderboard() {
  useTitle("Leaderboard");
  const board = useLeaderboard();
  const session = useSession();
  return (
    <main class="mx-auto w-full max-w-[1320px] flex-1 p-4 md:p-8">
      <Panel head={<h1 class="h2 text-lg">Leaderboard</h1>}>
        <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">
          <Async
            query={board}
            empty={(entries) => entries.length === 0}
            emptyView={<EmptyState title="Ladders open after the playtest" />}
          >
            {(entries) => (
              <>
                <div class="cap td flex gap-3.5 px-3.5" aria-hidden="true">
                  <span class="w-8 md:w-12">Rank</span>
                  <span class="flex-1">Commander</span>
                  <span class="w-16 max-md:hidden">Games</span>
                  <span class="w-16 whitespace-nowrap text-right">W / L</span>
                </div>
                <For each={entries()}>
                  {(entry) => <Row entry={entry} mine={entry.user.id === session.user()?.id} />}
                </For>
              </>
            )}
          </Async>
        </div>
      </Panel>
    </main>
  );
}

function Row(props: { entry: LeaderboardEntry; mine: boolean }) {
  const user = () => props.entry.user;
  return (
    <div class={["fr row py-2", { "is-sel": props.mine }]}>
      <span class="idx !min-w-0 w-8 md:w-12">{props.entry.rank}</span>
      <Avatar name={user().username} size="small" />
      <Show
        when={hasProfile(user())}
        fallback={<span class="td flex-1 truncate">{user().username}</span>}
      >
        <a
          class="rt flex-1 truncate py-2 text-base no-underline hover:underline"
          href={paths.users(user().id)}
        >
          {user().username}
        </a>
      </Show>
      <span class="t1 w-16 text-sm max-md:hidden">
        <span class="sr-only">Games </span>
        {props.entry.record.games}
      </span>
      <span class="num w-16 whitespace-nowrap text-right text-sm">
        <span class="sr-only">Wins </span>
        <span class="st-ok">{props.entry.record.wins}</span> / <span class="sr-only">Losses </span>
        {props.entry.record.losses}
      </span>
    </div>
  );
}
