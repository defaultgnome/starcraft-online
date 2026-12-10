import type { JSX } from "@solidjs/web";
import type { GameView } from "../gen/engine";
import { paths } from "../router";
import { Avatar } from "../ui/Avatar";
import { Icon } from "../ui/Icon";
import { IconButton } from "../ui/IconButton";
import { ToolsBar } from "./ToolsBar";
import { formatClock, type PlayerInfo, phase_labels } from "./view-model";

export function MatchBar(props: {
  view: GameView;
  players: [PlayerInfo, PlayerInfo];
  active: [boolean, boolean];
  /** The Supply Pool; null is unlimited (or not yet known). */
  supply_pool: number | null;
  /** Beside the clock: Concede. */
  actions?: JSX.Element;
}) {
  // One clock: the active player's.
  const timer = () => props.players[props.active[1] ? 1 : 0].timer_ms;
  return (
    <div class="panel flex flex-none flex-col">
      {/* biome-ignore lint/a11y/useSemanticElements: fieldset brings its own layout */}
      <div class="flex h-16.5 items-stretch max-md:h-14" role="group" aria-label="Match status">
        <PlayerSide player={props.players[0]} active={props.active[0]} />
        <div class="sbm border-e1 border-x whitespace-nowrap max-lg:!min-w-0 max-lg:!px-3">
          <span class="h2 text-base max-md:text-[13px]">Round {props.view.round}</span>
          <span class="flex items-center gap-2.5 text-xs max-md:text-[10px]">
            <span class="t1 font-semibold">{phase_labels[props.view.phase]}</span>
            <span class="bg-e1 h-3 w-px max-md:hidden" />
            <span class="tl max-md:hidden">
              Supply Pool <span class="num text-[13px]">{props.supply_pool ?? "—"}</span>
            </span>
          </span>
        </div>
        <PlayerSide player={props.players[1]} active={props.active[1]} mirrored />
      </div>
      <div
        class={[
          "border-e1 flex items-center justify-between gap-4 border-t px-3 py-2",
          // Narrow: the tools take their own line when Concede leaves them no room.
          "max-md:flex-wrap max-md:gap-2 max-md:px-2",
        ]}
      >
        <div class="flex items-center gap-2.5 max-md:gap-2">
          <IconButton icon="game-menu" label="Back to Play" href={paths.play()} size={18} />
          <div class="fr flex h-10.5 items-center gap-2.5 px-3.5 max-md:h-11 max-md:px-2">
            <span class="tl max-md:hidden">
              <Icon name="timer" size={16} />
            </span>
            <span class="cap td !text-[9px] max-md:hidden">Clock</span>
            <span class="num text-base" role="timer" aria-label="Clock">
              {formatClock(timer())}
            </span>
          </div>
          {props.actions}
        </div>
        <div class="ml-auto flex items-center gap-3">
          <span class="cap td !text-[9px] max-md:hidden">Tools</span>
          <ToolsBar />
        </div>
      </div>
    </div>
  );
}

/** One player's half, facing the centre. Seat 1 is mirrored. */
function PlayerSide(props: { player: PlayerInfo; active: boolean; mirrored?: boolean }) {
  return (
    <div
      class={["side min-w-0", props.active ? "on" : "off", { "flex-row-reverse": props.mirrored }]}
    >
      <div
        class={[
          "flex min-w-0 flex-1 items-center justify-end gap-3.5 px-4.5 max-md:px-2",
          props.mirrored ? "flex-row-reverse text-left" : "text-right",
        ]}
      >
        <div class="flex min-w-0 flex-col gap-0.5 leading-tight">
          <span class="x t0 truncate text-sm font-bold max-md:text-[11px]">
            {props.player.name}
          </span>
          <span class="tl truncate text-xs max-md:text-[10px]">{props.player.list}</span>
        </div>
        <span class="max-lg:hidden">
          <Avatar name={props.player.name} />
        </span>
      </div>
      <div class="vp !w-19.5 !border-0 max-md:!w-10">
        <span class="cap tl !text-[8px]">VP</span>
        <b>{props.player.vp ?? "—"}</b>
      </div>
    </div>
  );
}
