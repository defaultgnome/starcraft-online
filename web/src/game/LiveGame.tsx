// The game screen on the live channel: the server's view, drawn and kept current.
import { byId } from "../data/ids";
import { unitLabel } from "./unit-name";
import { createEffect, createMemo, createSignal, Match, Show, Switch } from "solid-js";
import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import { type GameChannelListeners, type HeldView, useGameChannel } from "../data/game-channel";
import type { Engine } from "../engine/engine";
import { useEngine } from "../engine/use-engine";
import { settings } from "../data/settings";
import { connection } from "../data/ws";
import type { GameInfo } from "../gen/api";
import type { ContentData } from "../gen/data";
import type { Command } from "../gen/engine";
import { ErrorState, Spinner } from "../ui/states";
import { toast } from "../ui/toast";
import { Board } from "./board/Board";
import { createBoard } from "./board/board-state";
import { GameScreen } from "./GameScreen";
import { Tooltip } from "./board/Tooltip";
import { ActionRing } from "./play/ActionRing";
import { Banners } from "./play/Banners";
import { DiceTray } from "./play/DiceTray";
import { diceShown } from "./play/dice-timing";
import { createFeedback } from "./play/feedback";
import { PlayControls } from "./play/PlayControls";
import { createPlay } from "./play/play-state";
import { useTurnAlert } from "./play/use-turn-alert";
import { EndNotice, GameActions } from "./GameEnd";
import { ScoreReview, ScoringButton } from "./ScoringView";
import { clockAt, rejectionMessage, reviewLeftMs, takesCommands } from "./room-status";
import { playersOf } from "./view-model";
import { sayEvents, saySelected } from "./voice/game-voices";

/** How often the running clock is redrawn. */
const clock_redraw_ms = 250;

interface LiveScreenProps {
  info: GameInfo;
  content: ContentData;
  held: HeldView;
  engine: () => Engine | null;
  onReviewOk(): void;
  /** The feed is live: commands can be answered. */
  live: boolean;
  send(command: Command): number | null;
  /** Set by the screen, so the channel's answers reach its controller. */
  listeners: GameChannelListeners;
}

export function LiveGame(props: { info: GameInfo }) {
  const content = useContentData(() => props.info.rules_version);
  const { engine, error } = useEngine();
  const relay: GameChannelListeners = {};
  const game = useGameChannel(() => props.info.game_id, engine, {
    onEvents: (events, ack) => relay.onEvents?.(events, ack),
    onReject: (client_id, reason) => {
      toast(rejectionMessage(reason), "error");
      relay.onReject?.(client_id, reason);
    },
  });
  const warnUnsent = (sent: boolean) => {
    if (!sent) toast("Not connected. Try again in a moment.", "error");
  };
  return (
    <Switch fallback={<Spinner />}>
      <Match when={error()}>{(message) => <ErrorState message={message()} />}</Match>
      <Match when={game.feed() === "unavailable"}>
        <ErrorState message="This game can't be opened right now." onRetry={game.retry} />
      </Match>
      <Match when={game.feed() === "out_of_step"}>
        <ErrorState
          message="This game fell out of step with the server. Reload the page."
          onRetry={() => window.location.reload()}
        />
      </Match>
      <Match when={game.held()}>
        {(held) => (
          <Async query={content}>
            {(data) => (
              <LiveScreen
                info={props.info}
                content={data()}
                held={held()}
                engine={engine}
                onReviewOk={() => warnUnsent(game.reviewOk())}
                live={game.feed() === "live"}
                send={game.send}
                listeners={relay}
              />
            )}
          </Async>
        )}
      </Match>
    </Switch>
  );
}

function LiveScreen(props: LiveScreenProps) {
  const now_ms = useNow(() => props.held.room.clock !== null || props.held.room.review !== null);
  const lost_at_ms = useLostAt();
  const clocks = createMemo(() => clockAt(props.held, now_ms(), lost_at_ms()));
  const names = () => namesOf(props.info);
  const players = createMemo(() => playersOf(props.held.view, props.content, names(), clocks));
  const feedback = liveFeedback(props, names);
  const board = createBoard({
    view: () => props.held.view,
    engine: () => props.engine(),
    name: (unit) => unitLabel(props.content, unit),
    deployments: () => props.content.deployment_cards,
    seat: () => props.info.seat,
    onTap: (unit, world) => {
      if (feedback.ready()) play.tap(unit, world);
    },
    onLeadingModelDrag: (drag) => {
      if (feedback.ready()) play.drag(drag);
    },
    draggable: (unit) => feedback.ready() && play.draggable(unit),
    onSpaceTap: () => {
      if (feedback.ready()) play.fire({ kind: "pass" });
    },
    glide: () => feedback.glide(),
    marks: () => feedback.marks(),
    shield: (unit) => byId(props.content.units, unit.profile)?.shield ?? null,
  });
  const over = () => !takesCommands(props.held.room, props.held.view.result !== null);
  // Commands wait out the score review between Rounds.
  const open = () => props.held.room.review === null && !over();
  const play = createPlay({
    view: () => props.held.view,
    seat: () => props.info.seat,
    engine: () => props.engine(),
    content: () => props.content,
    open: () => props.live && open() && feedback.ready(),
    over,
    send: (command) => props.send(command),
    board,
    onSelect: (unit) => saySelected(props.held.view, unit),
  });
  listen(props, play, feedback);
  // Not tied to the feed: a reconnect must not announce the same turn again.
  useTurnAlert(() => play.yours() && open());
  return (
    <GameScreen
      view={props.held.view}
      content={props.content}
      players={players()}
      you={props.info.seat}
      board={<Board board={board} />}
      ring={(unitModel) => (
        <Show when={feedback.ready()}>
          <ActionRing play={play} board={board} view={props.held.view} unitModel={unitModel} />
        </Show>
      )}
      tooltip={(unitModel) => <Tooltip board={board} unitModel={unitModel} />}
      overlay={<FeedbackOverlay feedback={feedback} names={names()} />}
      selected={board.selected()}
      hovered={board.hovered()}
      onHover={board.setHovered}
      onUnit={play.select}
      paying={play.paying()}
      onPay={play.pay}
      usableCards={play.usableCards()}
      onCard={(card) => play.fire({ kind: "ability", source: "card", card })}
      controls={
        <Show when={open() && feedback.ready()}>
          <LiveControls {...props} play={play} board={board} names={names()} />
        </Show>
      }
      actions={<Actions {...props} names={names()} />}
      notice={<Notices {...props} names={names()} now_ms={now_ms()} settled={feedback.settled()} />}
    />
  );
}

/** The command controls shown while the Round is open. */
function LiveControls(
  props: LiveScreenProps & {
    play: ReturnType<typeof createPlay>;
    board: ReturnType<typeof createBoard>;
    names: [string, string];
  },
) {
  return (
    <PlayControls
      play={props.play}
      view={props.held.view}
      content={props.content}
      names={props.names}
      you={props.info.seat}
      selected={props.board.selected()}
    />
  );
}

/** The line under the match bar, and the score review. */
function Notices(
  props: LiveScreenProps & { names: [string, string]; now_ms: number; settled: boolean },
) {
  return (
    <>
      <EndNotice {...props} mission={missionOf(props)} />
      <ScoreReview
        view={props.held.view}
        names={props.names}
        mission={missionOf(props)}
        room={props.held.room}
        seat={props.info.seat}
        left_ms={reviewLeftMs(props.held, props.now_ms)}
        settled={props.settled}
        onOk={props.onReviewOk}
      />
    </>
  );
}

/** What just happened, over the board: the banners and, if the player wants them, the dice. */
function FeedbackOverlay(props: {
  feedback: ReturnType<typeof createFeedback>;
  names: [string, string];
}) {
  return (
    <>
      <Banners feedback={props.feedback} />
      <Show when={diceShown(settings().gameplay)}>
        <DiceTray feedback={props.feedback} names={props.names} />
      </Show>
    </>
  );
}

function Actions(props: LiveScreenProps & { names: [string, string] }) {
  return (
    <>
      <ScoringButton view={props.held.view} names={props.names} mission={missionOf(props)} />
      <GameActions {...props} />
    </>
  );
}

function listen(
  props: LiveScreenProps,
  play: ReturnType<typeof createPlay>,
  feedback: ReturnType<typeof createFeedback>,
) {
  props.listeners.onEvents = (events, ack) => {
    play.received(events, ack);
    feedback.received(events);
  };
  props.listeners.onReject = play.rejected;
}

function missionOf(props: LiveScreenProps) {
  return byId(props.content.mission_cards, props.held.view.mission);
}

function namesOf(info: LiveScreenProps["info"]): [string, string] {
  const [first, second] = info.players;
  return [first?.user.username ?? "", second?.user.username ?? ""];
}

function liveFeedback(props: LiveScreenProps, names: () => [string, string]) {
  return createFeedback({
    view: () => props.held.view,
    content: () => props.content,
    names,
    settings,
    now_ms: () => performance.now(),
    seat: () => props.info.seat,
    speak: sayEvents,
    // The score review's dialog; a spectator has none.
    held: () => props.info.seat !== null && props.held.room.review !== null,
  });
}

/** When the connection was last lost, or `null`. */
function useLostAt(): () => number | null {
  const [lost_at_ms, setLostAt] = createSignal<number | null>(null);
  createEffect(
    () => connection() === "open",
    (open) => {
      if (!open) setLostAt(Date.now());
    },
  );
  return lost_at_ms;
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
