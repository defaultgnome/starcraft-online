import { Async } from "../data/Async";
import { useContentData } from "../data/content";
import fixture from "../fixtures/game_view.json";
import { GameScreen } from "../game/GameScreen";
import type { PlayerInfo } from "../game/view-model";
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
  return (
    <Async query={content}>
      {(data) => <GameScreen view={view} content={data()} players={players} />}
    </Async>
  );
}
