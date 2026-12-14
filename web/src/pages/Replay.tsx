import { useParams } from "@solidjs/router";
import { Match, Show, Switch } from "solid-js";
import { Async } from "../data/Async";
import { ApiError } from "../data/errors";
import { parseId } from "../data/ids";
import { useGameInfo, useReplay } from "../data/queries";
import { ReplayGame } from "../game/ReplayGame";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { EmptyState } from "../ui/states";

export default function Replay() {
  useTitle("Replay");
  const params = useParams<{ id: string }>();
  return (
    <Show when={parseId(params.id)} fallback={<NoReplay />} keyed>
      {(id) => <Found game_id={id} />}
    </Show>
  );
}

function Found(props: { game_id: number }) {
  const info = useGameInfo(() => props.game_id);
  const replay = useReplay(() => props.game_id);
  const missing = () =>
    replay.isLoadingError && replay.error instanceof ApiError && replay.error.status === 404;
  return (
    <Switch
      fallback={
        <Async query={info} errorAction={<BackToHistory />}>
          {(found) => (
            <Async query={replay} errorAction={<BackToHistory />}>
              {(data) => <ReplayGame info={found()} replay={data()} />}
            </Async>
          )}
        </Async>
      }
    >
      <Match when={missing()}>
        <NoReplay />
      </Match>
    </Switch>
  );
}

function NoReplay() {
  return (
    <EmptyState
      title="No replay for this game"
      body="Replays are deleted a week after the game ends."
      action={<BackToHistory />}
    />
  );
}

function BackToHistory() {
  return (
    <Button size="small" href={paths.history()}>
      Back to History
    </Button>
  );
}
