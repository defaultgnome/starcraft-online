// The game screen over a finished game: the same board, stepped through one action at a time.
import {
  createEffect,
  createMemo,
  createSignal,
  Match,
  Show,
  snapshot,
  Switch,
  untrack,
} from "solid-js";
import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import { byId } from "../data/ids";
import { settings } from "../data/settings";
import type { Engine } from "../engine/engine";
import { useEngine } from "../engine/use-engine";
import type { GameInfo } from "../gen/api";
import type { ContentData } from "../gen/data";
import type { GameView, Replay } from "../gen/engine";
import { paths } from "../router";
import { Icon } from "../ui/Icon";
import { ErrorState, Spinner } from "../ui/states";
import { Board } from "./board/Board";
import { createBoard } from "./board/board-state";
import { Tooltip } from "./board/Tooltip";
import { GameScreen } from "./GameScreen";
import { Banners } from "./play/Banners";
import { DiceTray } from "./play/DiceTray";
import { diceShown } from "./play/dice-timing";
import { createFeedback, type Feedback } from "./play/feedback";
import { ReplayControls } from "./ReplayControls";
import { createReplay, roundStarts } from "./replay";
import { ScoringButton } from "./ScoringView";
import { unitLabel } from "./unit-name";
import { playersOf } from "./view-model";
import { sayEvents, saySelected } from "./voice/game-voices";

interface ReplayProps {
  info: GameInfo;
  replay: Replay;
}

interface ScreenProps extends ReplayProps {
  content: ContentData;
  engine: Engine;
}

export function ReplayGame(props: ReplayProps) {
  const content = useContentData(() => props.info.rules_version);
  const { engine, error } = useEngine();
  return (
    <Switch fallback={<Spinner />}>
      <Match when={error()}>{(message) => <ErrorState message={message()} />}</Match>
      <Match when={engine()}>
        {(loaded) => (
          <Async query={content}>
            {(data) => <ReplayScreen {...props} content={data()} engine={loaded()} />}
          </Async>
        )}
      </Match>
    </Switch>
  );
}

function ReplayScreen(props: ScreenProps) {
  // A finished game never changes: plain objects, not the query's reactive ones.
  const data = untrack(() => snapshot(props.replay));
  const replay = createReplay(
    untrack(() => props.engine),
    data.start,
    data.steps,
  );
  const [position, setPosition] = createSignal(0);
  const answer = createMemo(() => replay.viewAt(position()));
  // Keeps the last good view: the screen below is taken down on a failure.
  const view = createMemo((previous: GameView | undefined) => {
    const made = answer();
    return "ok" in made ? made.ok : (previous ?? data.start);
  });
  return (
    <Show
      when={!("failure" in answer())}
      fallback={<ErrorState message="This replay can't be shown." />}
    >
      <Table
        {...props}
        replay={data}
        view={view()}
        position={position()}
        setPosition={setPosition}
      />
    </Show>
  );
}

function Table(
  props: ScreenProps & { view: GameView; position: number; setPosition(position: number): void },
) {
  const names = (): [string, string] => {
    const [first, second] = props.info.players;
    return [first?.user.username ?? "", second?.user.username ?? ""];
  };
  const players = createMemo(() =>
    playersOf(props.view, props.content, names(), () => [null, null]),
  );
  const feedback: Feedback = createFeedback({
    view: () => props.view,
    content: () => props.content,
    names,
    settings,
    now_ms: () => performance.now(),
    seat: () => null,
    speak: sayEvents,
  });
  const select = (unit: number | null) => {
    board.select(unit);
    if (unit !== null) saySelected(props.view, unit);
  };
  const board = createBoard({
    view: () => props.view,
    engine: () => props.engine,
    name: (unit) => unitLabel(props.content, unit),
    deployments: () => props.content.deployment_cards,
    seat: () => null,
    onTap: select,
    glide: () => feedback.glide(),
    marks: () => feedback.marks(),
    shield: (unit) => byId(props.content.units, unit.profile)?.shield ?? null,
  });
  const playback = createPlayback(props, feedback);
  const rounds = createMemo(() => roundStarts(props.replay.steps));
  const mission = () => byId(props.content.mission_cards, props.view.mission);
  return (
    <GameScreen
      view={props.view}
      content={props.content}
      players={players()}
      you={null}
      board={<Board board={board} />}
      tooltip={(unitModel) => <Tooltip board={board} unitModel={unitModel} />}
      overlay={
        <>
          <Banners feedback={feedback} />
          <Show when={diceShown(settings().gameplay)}>
            <DiceTray feedback={feedback} names={names()} />
          </Show>
        </>
      }
      selected={board.selected()}
      hovered={board.hovered()}
      onHover={board.setHovered}
      onUnit={select}
      controls={
        <ReplayControls
          {...playback}
          position={props.position}
          length={props.replay.steps.length}
          round={props.view.round}
          rounds={rounds()}
        />
      }
      actions={
        <>
          <ScoringButton view={props.view} names={names()} mission={mission()} />
          {/* The `download` name also keeps the router from taking the click. */}
          <a
            role="menuitem"
            class="pm-i"
            href={`/api/games/${props.info.game_id}/export.json`}
            download={`match-${props.info.game_id}.json`}
          >
            <Icon name="download" />
            Download match
          </a>
          <a role="menuitem" class="pm-i" href={paths.history()}>
            <Icon name="history" />
            Back to History
          </a>
        </>
      }
    />
  );
}

/** Where the replay is and whether it runs: auto-play steps one action a second, times speed. */
function createPlayback(
  props: ScreenProps & { position: number; setPosition(position: number): void },
  feedback: Feedback,
) {
  const [playing, setPlaying] = createSignal(false);
  const [speed, setSpeed] = createSignal("1");
  const length = () => props.replay.steps.length;
  // Only a step forward is told: nothing has "just happened" after a step back or a jump.
  const forward = () => {
    const events = props.replay.steps[props.position];
    if (!events) return;
    feedback.received(events);
    props.setPosition(props.position + 1);
    if (props.position + 1 >= length()) setPlaying(false);
  };
  const jump = (position: number) => {
    setPlaying(false);
    feedback.clear();
    props.setPosition(position);
  };
  createEffect(
    () => [playing(), speed()] as const,
    ([on, per_second]) => {
      if (!on) return;
      // A step waits for the big banners: they would fall behind, and play on after Pause.
      const step = () => {
        if (!feedback.announcingBig()) forward();
      };
      const timer = setInterval(step, 1000 / Number(per_second));
      return () => clearInterval(timer);
    },
  );
  return {
    get playing() {
      return playing();
    },
    get speed() {
      return speed();
    },
    onSpeed: setSpeed,
    onForward: forward,
    onJump: jump,
    onPlayPause() {
      // Play at the end starts over.
      if (!playing() && props.position >= length()) jump(0);
      setPlaying(!playing());
    },
  };
}
