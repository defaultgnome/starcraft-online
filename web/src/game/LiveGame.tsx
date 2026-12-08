// The game screen on the live channel: the server's view, drawn and kept current.
import { createEffect, createMemo, createSignal, Match, Show, Switch } from "solid-js";
import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import { type GameState, useGameChannel } from "../data/game-channel";
import type { Engine } from "../engine/engine";
import { useEngine } from "../engine/use-engine";
import type { GameInfo } from "../gen/api";
import type { ContentData } from "../gen/data";
import { ErrorState, Spinner } from "../ui/states";
import { toast } from "../ui/toast";
import { Board } from "./board/Board";
import { createBoard } from "./board/board-state";
import { GameScreen } from "./GameScreen";
import { RoomNotice } from "./RoomNotice";
import { clockAt, rejectionMessage } from "./room-status";
import { playersOf } from "./view-model";

/** How often the running clock is redrawn. */
const clock_redraw_ms = 250;

interface TableProps {
  info: GameInfo;
  content: ContentData;
  state: GameState;
  engine: () => Engine | null;
  onPlayOn(): void;
}

export function LiveGame(props: { info: GameInfo }) {
  const content = useContentData(() => props.info.rules_version);
  const { engine, error } = useEngine();
  const game = useGameChannel(() => props.info.game_id, engine, {
    onReject: (_, reason) => toast(rejectionMessage(reason), "error"),
  });
  const playOn = () => {
    if (!game.playOn()) toast("Not connected. Try again in a moment.", "error");
  };
  return (
    <Switch fallback={<Spinner />}>
      <Match when={error()}>{(message) => <ErrorState message={message()} />}</Match>
      <Match when={game.feed() === "unavailable"}>
        <ErrorState message="This game can't be opened right now." onRetry={game.retry} />
      </Match>
      <Match when={game.state()}>
        {(state) => (
          <Async query={content}>
            {(data) => (
              <Table
                info={props.info}
                content={data()}
                state={state()}
                engine={engine}
                onPlayOn={playOn}
              />
            )}
          </Async>
        )}
      </Match>
    </Switch>
  );
}

function Table(props: TableProps) {
  const now_ms = useNow(() => props.state.room.clock !== null);
  const clocks = createMemo(() => clockAt(props.state, now_ms()));
  const names = (): [string, string] => {
    const [first, second] = props.info.players;
    return [first?.user.username ?? "", second?.user.username ?? ""];
  };
  const players = createMemo(() => playersOf(props.state.view, props.content, names(), clocks));
  // Picking and the tools only: sending moves is not built yet.
  const board = createBoard({
    view: () => props.state.view,
    engine: () => props.engine(),
    name: (unit) =>
      props.content.units.find((profile) => profile.id === unit.profile)?.name ?? unit.profile,
  });
  return (
    <GameScreen
      view={props.state.view}
      content={props.content}
      players={players()}
      you={props.info.seat}
      board={<Board board={board} />}
      notice={
        <Show when={props.state.room.result}>
          <RoomNotice
            room={props.state.room}
            seat={props.info.seat}
            names={names()}
            onPlayOn={props.onPlayOn}
          />
        </Show>
      }
    />
  );
}

/** The time, redrawn while `ticking`. */
function useNow(ticking: () => boolean): () => number {
  const [now_ms, setNow] = createSignal(Date.now());
  createEffect(
    () => ticking(),
    (on) => {
      if (!on) return;
      const timer = setInterval(() => setNow(Date.now()), clock_redraw_ms);
      return () => clearInterval(timer);
    },
  );
  return now_ms;
}
