import { unitLabel } from "../game/unit-name";
import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import { useEngine } from "../engine/use-engine";
import fixture from "../fixtures/game_view.json";
import { fixtureUnit } from "../fixtures/unit";
import { Board } from "../game/board/Board";
import { type BoardModel, createBoard } from "../game/board/board-state";
import { GameScreen } from "../game/GameScreen";
import { PlayControls } from "../game/play/PlayControls";
import { createPlay } from "../game/play/play-state";
import type { PlayerInfo } from "../game/view-model";
import type { ContentData } from "../gen/data";
import type { GameView, Player, Unit } from "../gen/engine";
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
const raw = fixture as unknown as Pick<
  GameView,
  "rules_version" | "round" | "phase" | "map" | "decisions"
> & {
  units: Parameters<typeof fixtureUnit>[0][];
};
const player = (): Player => ({
  colour: null,
  faction_card: null,
  cards: [],
  victory_points: 0,
  victory_points_supply: 0,
  score_log: [],
  supply_lost_round: 0,
  passed: false,
  reaction_used: false,
  reserves_hidden: null,
  edges_denied: [],
});
// The fixture predates these view fields; the engine always sends them.
const base: GameView = {
  stage: "playing",
  mission: null,
  deployment: null,
  roster: "open",
  players: [player(), player()],
  first_player: 0,
  first_player_locked: true,
  active_player: 0,
  removed_terrain: [],
  markers: [],
  tokens: [],
  result: null,
  next_activation: null,
  activations_owed: [],
  unit_id_next: 7,
  token_id_next: 1,
  charge: null,
  ...raw,
  units: raw.units.map(fixtureUnit),
};
const [marines, marauders] = base.units as [Unit, Unit];
// The fixture's Units are completed (statuses, facing; every Base round): add a Hydralisk (oval)
// and a Raven (cross) turned different ways, to see the shapes drawn and hit.
const oval = { oval: { radius: 79, half_spine: 118 } };
const cross = { cross: { radius: 4, half_spine: 193 } };
const shaped = (id: number, profile: Unit["profile"], shape: Unit["models"][number]["base"]) => ({
  ...marines,
  id,
  profile,
  owner: 0,
  models: [
    { position: { x: 1400, y: 1000 + 300 * id }, base: shape, facing: 0, damage: 0 },
    { position: { x: 1700, y: 1000 + 300 * id }, base: shape, facing: 16, damage: 0 },
    { position: { x: 2000, y: 1000 + 300 * id }, base: shape, facing: 8, damage: 0 },
  ],
});
const view: GameView = {
  ...base,
  mission: "frontlines",
  units: [
    ...base.units,
    { ...marauders, id: 3, owner: 0, deployed: false },
    { ...marines, id: 4, owner: 1, models: [] },
    shaped(5, "hydralisk", oval),
    shaped(6, "raven", cross),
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
    name: (unit) => unitLabel(props.content, unit),
    onTap: (unit, world) => play.tap(unit, world),
    onLeadingModelDrag: (drag) => play.drag(drag),
    draggable: (unit) => play.draggable(unit),
    onSpaceTap: () => play.pass(),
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
  return (
    <GameScreen
      view={view}
      content={props.content}
      players={players}
      board={<Board board={board} />}
      selected={board.selected()}
      onUnit={play.select}
      controls={
        <PlayControls
          play={play}
          view={view}
          content={props.content}
          names={[players[0].name, players[1].name]}
          seat={0}
          selected={board.selected()}
        />
      }
    />
  );
}
