import { useParams } from "@solidjs/router";
import { Match, Show, Switch } from "solid-js";
import { Async } from "../data/Async";
import { parseId } from "../data/ids";
import { useGameInfo } from "../data/queries";
import { LiveGame } from "../game/LiveGame";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { EmptyState } from "../ui/states";

export default function Game() {
  useTitle("Game");
  const params = useParams<{ id: string }>();
  return (
    <Switch>
      <Match when={parseId(params.id) === null}>
        <EmptyState
          title="No such game"
          action={
            <Button size="small" href={paths.play()}>
              Back to Play
            </Button>
          }
        />
      </Match>
      <Match when={parseId(params.id)}>{(id) => <Found game_id={id()} />}</Match>
    </Switch>
  );
}

function Found(props: { game_id: number }) {
  const info = useGameInfo(() => props.game_id);
  return (
    <Async query={info}>
      {/* Keyed by the game: another game starts from nothing. */}
      {(data) => (
        <Show when={data().game_id} keyed>
          {(_) => <LiveGame info={data()} />}
        </Show>
      )}
    </Async>
  );
}
