import { profileName } from "../game/unit-name";
import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import { useEngine } from "../engine/use-engine";
import fixture from "../fixtures/game_view.json";
import { Board } from "../game/board/Board";
import { type BoardModel, createBoard } from "../game/board/board-state";
import { GameScreen } from "../game/GameScreen";
import { Tooltip } from "../game/board/Tooltip";
import { ActionRing } from "../game/play/ActionRing";
import { Banners } from "../game/play/Banners";
import { bannersOf } from "../game/play/banner";
import { createFeedback, type Feedback } from "../game/play/feedback";
import { PlayControls } from "../game/play/PlayControls";
import { createPlay } from "../game/play/play-state";
import type { PlayerInfo } from "../game/view-model";
import type { ContentData } from "../gen/data";
import {
  casualties,
  choice,
  draftPick,
  reactionWindow,
  unitTurn,
} from "../game/play/test-decisions";
import type { Decision, Event, GameView, Unit } from "../gen/engine";
import { settings } from "../data/settings";
import { useTitle } from "../shell/title";

const players: [PlayerInfo, PlayerInfo] = [
  {
    name: "Commander Mira",
    list: "Iron Vanguard",
    vp: 7,
    timer_ms: 84_000,
    cards: {
      faction_card: "raynors_raiders",
      tactical_cards: ["barracks", "academy"],
      creep_card: null,
    },
  },
  {
    name: "Vex Halloran",
    list: "Crimson Host",
    vp: 5,
    timer_ms: null,
    cards: {
      faction_card: "terran_armed_forces",
      tactical_cards: ["factory", "armory"],
      creep_card: null,
    },
  },
];

// The fixture only has deployed Units: add a reserved and a destroyed one to show every state.
const base = fixture as GameView;
const [marines, marauders] = base.units as [Unit, Unit];
// `?decision=choice|reaction|casualties|unit_turn|draft_deployment` puts that decision on top, to
// check the floating card against the board's size.
const decisions: Record<string, Decision> = {
  choice: choice("colour"),
  reaction: reactionWindow(0),
  casualties: casualties(0, 1, [0], 2),
  unit_turn: unitTurn(0, "before_action"),
  draft_deployment: draftPick("remove_deployment", [0, 1, 2, 3]),
};
const asked = new URLSearchParams(window.location.search).get("decision");
const view: GameView = {
  ...base,
  mission: "frontlines",
  deployment: "breach",
  decisions: asked !== null && asked in decisions ? [decisions[asked] as Decision] : base.decisions,
  units: [
    // The Marauder already activated this phase: drawn dimmed, its row marked.
    ...base.units.map((unit) =>
      unit === marauders ? { ...unit, activated_in: "movement" as const } : unit,
    ),
    { ...marauders, id: 3, owner: 0, deployed: false },
    { ...marines, id: 4, owner: 1, models: [] },
  ],
};

export default function DevGame() {
  useTitle("Game fixture");
  const content = useContentData();
  return <Async query={content}>{(data) => <Table content={data()} />}</Async>;
}

// The live screen's controller over the fixture: everything can be tried, nothing is sent.
function Table(props: { content: ContentData }) {
  const { engine, error } = useEngine();
  const board: BoardModel = createBoard({
    view: () => view,
    engine,
    engine_error: error,
    name: (unit) => profileName(props.content, unit.profile),
    deployments: () => props.content.deployment_cards,
    seat: () => 0,
    onTap: (unit, world) => play.tap(unit, world),
    onDoubleTap: (world) => play.doubleTap(world),
    onLeadingModelDrag: (drag) => play.drag(drag),
    draggable: (unit) => play.draggable(unit),
    onSpaceTap: () => play.fire({ kind: "pass" }),
  });
  const play = createPlay({
    view: () => view,
    seat: () => 0,
    engine,
    content: () => props.content,
    open: () => true,
    send: () => null,
    unsent: "Fixture: nothing is sent.",
    board,
  });
  const feedback = createFeedback({
    view: () => view,
    content: () => props.content,
    names: () => [players[0].name, players[1].name],
    settings,
    now_ms: () => performance.now(),
    seat: () => 0,
  });
  return (
    <GameScreen
      view={view}
      content={props.content}
      players={players}
      board={<Board board={board} />}
      ring={(unitModel) => (
        <ActionRing play={play} board={board} view={view} unitModel={unitModel} />
      )}
      tooltip={(unitModel) => <Tooltip board={board} unitModel={unitModel} />}
      overlay={
        <>
          <Banners feedback={feedback} />
          <SampleBanners feedback={feedback} content={props.content} />
        </>
      }
      selected={board.selected()}
      hovered={board.hovered()}
      onHover={board.setHovered}
      onUnit={play.select}
      controls={
        <PlayControls
          play={play}
          view={view}
          content={props.content}
          names={[players[0].name, players[1].name]}
          seat={0}
        />
      }
    />
  );
}

const sample: Event[] = [
  { round_started: { round: 2 } } as Event,
  { phase_started: { round: 2, phase: "movement" } },
  { activation_started: { player: 0 } },
  { unit_activated: { unit: 2 } },
  { deployment_set: "breach" },
];

/** Dev only: fires each kind of banner and a feed line, to look at them. */
function SampleBanners(props: { feedback: Feedback; content: ContentData }) {
  const fire = (events: Event[]) =>
    props.feedback.announce(
      bannersOf(events, {
        view,
        content: props.content,
        names: [players[0].name, players[1].name],
        seat: 0,
        effects: settings().video.effects,
        // Eight times as long, to look at.
        game_speed_percent: settings().video.game_speed_percent / 8,
      }),
    );
  return (
    <div class="!absolute top-16 left-4 z-20 flex gap-1">
      <button type="button" class="btn" onClick={() => fire(sample.slice(0, 2))}>
        Big banner
      </button>
      <button type="button" class="btn" onClick={() => fire(sample.slice(3))}>
        Small banners
      </button>
    </div>
  );
}
