// The check above a Unit losing Models: once enough are picked, it removes them.
import { Show } from "solid-js";
import { byId } from "../../data/ids";
import type { GameView } from "../../gen/engine";
import { Icon } from "../../ui/Icon";
import type { BoardModel } from "../board/board-state";
import type { Play } from "./play-state";
import { badgeSpot, dock_bottom_px, petal_class, ringedModels } from "./ring-layout";

export function CasualtyCheck(props: { play: Play; board: BoardModel; view: GameView }) {
  const spot = () => {
    const decision = props.play.decision();
    if (decision === null || !("casualties" in decision)) return null;
    if (!props.play.yours() || !props.play.confirmable() || props.board.gripping()) return null;
    const unit = byId(props.view.units, decision.casualties.unit);
    const models = ringedModels(unit?.models ?? [], null) ?? [];
    const size = props.board.size();
    // Panned off the board: the check is the mouse's only confirm, so it waits above the dock.
    return (
      badgeSpot(models, props.board.camera(), size) ?? {
        x: size.width / 2,
        y: size.height - dock_bottom_px,
      }
    );
  };
  return (
    <div class="pointer-events-none absolute inset-0 z-10">
      <Show when={spot()}>
        {(at) => (
          <button
            type="button"
            class={[petal_class, "is-sel"]}
            style={{ left: `${at().x - 20}px`, top: `${at().y - 20}px` }}
            aria-label="Remove casualties"
            title="Remove casualties"
            onClick={() => props.play.confirm()}
          >
            <Icon name="check" size={20} />
          </button>
        )}
      </Show>
    </div>
  );
}
