import { useParams } from "@solidjs/router";
import { Match, Show, Switch } from "solid-js";
import { Async } from "../data/Async";
import { parseId } from "../data/ids";
import { useGameInfo } from "../data/queries";
import type { GameInfo, GameScore } from "../gen/api";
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
          {(_) => (
            <Show when={data().summary} fallback={<LiveGame info={data()} />}>
              {(scores) => <GameSummary info={data()} scores={scores()} />}
            </Show>
          )}
        </Show>
      )}
    </Async>
  );
}

/** A game whose replay is deleted: only its final score is left. */
function GameSummary(props: { info: GameInfo; scores: GameScore[] }) {
  const name = (seat: number) => props.info.players[seat]?.user.username ?? "";
  const outcome = () => {
    const winner = props.scores.findIndex((score) => score.result === "win");
    if (winner >= 0) return `${name(winner)} won.`;
    return props.scores[0]?.result === "draw" ? "A draw." : "No result.";
  };
  return (
    <EmptyState
      title={`${name(0)} ${props.scores[0]?.vp}–${props.scores[1]?.vp} ${name(1)}`}
      body={`${outcome()} Replays are deleted a week after the game ends.`}
      action={
        <Button size="small" href={paths.history()}>
          Back to History
        </Button>
      }
    />
  );
}
