import { useParams } from "@solidjs/router";
import { useGameChannel } from "../data/game-channel";
import { parseId } from "../data/ids";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { EmptyState } from "../ui/states";

// The game pillar wires the live feed to this.
export { GameScreen } from "../game/GameScreen";

export default function Game() {
  useTitle("Game");
  const params = useParams<{ id: string }>();
  useGameChannel(() => parseId(params.id));
  return (
    <main class="flex flex-1 items-center justify-center">
      <EmptyState
        title="Game feed lands with the game pillar"
        action={
          <Button size="small" href={paths.play()}>
            Back to Play
          </Button>
        }
      />
    </main>
  );
}
