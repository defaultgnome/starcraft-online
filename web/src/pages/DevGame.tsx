import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import { useEngine } from "../engine/use-engine";
import fixture from "../fixtures/game_view.json";
import { Board } from "../game/board/Board";
import { type BoardModel, createBoard } from "../game/board/board-state";
import { GameScreen } from "../game/GameScreen";
import { tools } from "../game/tools";
import type { PlayerInfo } from "../game/view-model";
import type { ContentData } from "../gen/data";
import type { GameView, Unit } from "../gen/engine";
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
const view: GameView = {
  ...base,
  mission: "frontlines",
  units: [
    ...base.units,
    { ...marauders, id: 3, owner: 0, deployed: false },
    { ...marines, id: 4, owner: 1, models: [] },
  ],
};

export default function DevGame() {
  useTitle("Game fixture");
  const content = useContentData();
  return <Async query={content}>{(data) => <Table content={data()} />}</Async>;
}

// A demo of the board's seams: picks and drags show the engine's answers, nothing is sent.
function Table(props: { content: ContentData }) {
  const { engine, error } = useEngine();
  const board: BoardModel = createBoard({
    view: () => view,
    engine,
    engine_error: error,
    name: (unit) =>
      props.content.units.find((profile) => profile.id === unit.profile)?.name ?? unit.profile,
    onTap: (unit) => {
      const selected = board.selected();
      const aiming = tools().line_of_sight && selected !== null;
      if (aiming && unit !== null && unit !== selected) return board.setSightTarget(unit);
      board.select(unit);
      board.setReach(unit === null ? null : { unit, leader: 0, distance: null });
      board.setDraft(null);
    },
    draggable: (unit) => unit.id === board.selected(),
    onLeadingModelDrag: ({ phase, unit, leading_model, to }) => {
      if (phase === "cancel") return board.setDraft(null);
      // Only on a change: each new reach reruns the shading, too slow for every drag frame.
      const reach = board.reach();
      if (reach?.unit !== unit || reach.leader !== leading_model) {
        board.setReach({ unit, leader: leading_model, distance: null });
      }
      const move = {
        unit,
        leader: leading_model,
        to,
        waypoints: null,
        distance: null,
        charge_targets: [],
      };
      board.setDraft(move);
    },
  });
  return (
    <GameScreen
      view={view}
      content={props.content}
      players={players}
      board={<Board board={board} />}
    />
  );
}
