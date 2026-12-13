import { For, Show } from "solid-js";
import { hasProfile } from "./profile/has-profile";
import { Async } from "../data/Async";
import { useHistory } from "../data/queries";
import { useSession } from "../data/session";
import type { GameResult, GameStatus, HistoryEntry } from "../gen/api";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { Panel } from "../ui/Panel";
import { ResumeButton } from "../ui/ResumeButton";
import { EmptyState } from "../ui/states";
import { FACTION_NAMES, scaleLabel } from "../ui/values";

const results: Record<GameResult, { label: string; tone: string }> = {
  win: { label: "Win", tone: "st-ok" },
  loss: { label: "Loss", tone: "st-lock" },
  draw: { label: "Draw", tone: "t1" },
};

// Shown for a game without a result.
const statuses: Record<GameStatus, string> = {
  setup: "Setup",
  live: "Live",
  saved: "Saved",
  finished: "Finished",
  abandoned: "Abandoned",
};

const date_format = new Intl.DateTimeFormat("en", { dateStyle: "medium" });

export default function History() {
  useTitle("History");
  const session = useSession();
  const history = useHistory(() => session.user()?.id ?? null);
  return (
    <main class="mx-auto w-full max-w-[1320px] flex-1 p-4 md:p-8">
      <Panel head={<h1 class="h2 text-lg">History</h1>}>
        <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">
          <Async
            query={history}
            empty={(page) => page.entries.length === 0}
            emptyView={
              <EmptyState
                title="No games yet"
                body="Finished games show up here."
                action={
                  <Button variant="cta" href={paths.play()}>
                    Play
                  </Button>
                }
              />
            }
          >
            {(page) => <For each={page().entries}>{(entry) => <Row entry={entry} />}</For>}
          </Async>
        </div>
      </Panel>
    </main>
  );
}

function Row(props: { entry: HistoryEntry }) {
  const result = () => {
    const value = props.entry.me.result;
    return value ? results[value] : { label: statuses[props.entry.status], tone: "st-eq" };
  };
  const score = () => `${props.entry.me.vp}–${props.entry.opponent.vp} VP`;
  const opponent = () => props.entry.opponent.user;
  return (
    <div class="fr row py-3">
      <span class="idx w-14 flex-col !items-start justify-center gap-1 text-sm md:w-24">
        <span class={["uppercase", result().tone]}>{result().label}</span>
        <span class="whitespace-nowrap text-[12px] md:hidden">{score()}</span>
      </span>
      <div class="flex min-w-0 flex-1 flex-col leading-tight">
        <Show
          when={hasProfile(opponent())}
          fallback={<span class="td truncate text-base">{opponent().username}</span>}
        >
          <a
            class="rt truncate text-base no-underline hover:underline"
            href={paths.users(opponent().id)}
          >
            {opponent().username}
          </a>
        </Show>
        <span class="tl text-[13px]">
          <Show when={props.entry.readable} fallback="Details unavailable: its content changed">
            {FACTION_NAMES[props.entry.me.faction]} vs {FACTION_NAMES[props.entry.opponent.faction]}
            {" · "}
            {scaleLabel(props.entry.scale)} · {props.entry.ranked ? "Ranked" : "Casual"}
          </Show>
        </span>
        <span class="td text-[13px] md:hidden">
          {date_format.format(props.entry.created_at_s * 1000)}
        </span>
      </div>
      <span class="num text-sm max-md:hidden" title="Victory Points">
        <Show when={props.entry.readable}>{score()}</Show>
      </span>
      <span class="t1 w-28 text-sm max-md:hidden">
        {date_format.format(props.entry.created_at_s * 1000)}
      </span>
      <Show when={props.entry.status === "saved"} fallback={<ReplayButton entry={props.entry} />}>
        <ResumeButton game_id={props.entry.game_id} />
      </Show>
    </div>
  );
}

function ReplayButton(props: { entry: HistoryEntry }) {
  const watchable = () => props.entry.status === "finished" && props.entry.readable;
  return (
    <Button
      size="small"
      href={paths.game(props.entry.game_id).replay()}
      disabled={!watchable()}
      title={watchable() ? undefined : "No replay for this game"}
      class="max-md:!px-3"
    >
      Replay
    </Button>
  );
}
