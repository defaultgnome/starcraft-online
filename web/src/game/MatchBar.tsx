import type { JSX } from "@solidjs/web";
import { createSignal, For, Show } from "solid-js";
import type { MissionCard } from "../gen/data";
import type { GameView } from "../gen/engine";
import { Avatar } from "../ui/Avatar";
import { Icon } from "../ui/Icon";
import { InfoPopover } from "../ui/InfoPopover";
import { GameMenu } from "./GameMenu";
import { ScoringDialog } from "./ScoringView";
import {
  type ChipInfo,
  formatClock,
  missionChip,
  type PlayerInfo,
  phase_labels,
} from "./view-model";

/** The one HUD row: ≡ menu, player, both clocks and the round in the middle, player. */
export function MatchBar(props: {
  view: GameView;
  players: [PlayerInfo, PlayerInfo];
  active: [boolean, boolean];
  /** The seats on the left and on the right, as the side panels stand. */
  order: [0 | 1, 0 | 1];
  /** The Supply Pool; "∞" is unlimited, null is not yet known. */
  supply_pool: number | "∞" | null;
  /** The Mission Card, once set. */
  mission: MissionCard | undefined;
  /** In the ≡ menu, above Settings: Scoring, Save, Concede. */
  actions?: JSX.Element;
}) {
  const left = () => props.players[props.order[0]];
  const right = () => props.players[props.order[1]];
  // Either player's VP opens it.
  const [scoring, setScoring] = createSignal(false);
  const chip = () => (props.mission ? missionChip(props.mission) : null);
  return (
    // biome-ignore lint/a11y/useSemanticElements: fieldset brings its own layout
    <div class="panel flex h-12 flex-none items-stretch" role="group" aria-label="Match status">
      <GameMenu>{props.actions}</GameMenu>
      <PlayerSide
        player={left()}
        active={props.active[props.order[0]]}
        onScoring={() => setScoring(true)}
      />
      <div
        class={[
          "border-e1 flex flex-none items-center gap-3 border-x px-4 whitespace-nowrap",
          "max-md:gap-1.5 max-md:px-1.5",
        ]}
      >
        <Clock player={left()} />
        <span class="h2 text-sm max-md:text-xs">Round {props.view.round}</span>
        <span class="t1 text-xs font-semibold max-md:text-[10px]">
          {phase_labels[props.view.phase]}
        </span>
        <Chip label="Mission" card={chip()} />
        <span class="tl text-xs max-lg:hidden">
          Pool <span class="num text-[13px]">{props.supply_pool ?? "—"}</span>
        </span>
        <Clock player={right()} />
      </div>
      <PlayerSide
        player={right()}
        active={props.active[props.order[1]]}
        onScoring={() => setScoring(true)}
        mirrored
      />
      <ScoringDialog
        open={scoring()}
        onClose={() => setScoring(false)}
        view={props.view}
        names={[props.players[0].name, props.players[1].name]}
        mission={props.mission}
      />
    </div>
  );
}

function Clock(props: { player: PlayerInfo }) {
  return (
    <span class="flex items-center gap-1.5">
      <span class="tl max-md:hidden">
        <Icon name="timer" size={14} />
      </span>
      <span
        class="num text-sm max-md:text-xs"
        role="timer"
        aria-label={`${props.player.name}'s clock`}
      >
        {formatClock(props.player.timer_ms)}
      </span>
    </span>
  );
}

/** A card's name in the middle of the bar, its text behind an ⓘ. Hidden when room runs short. */
function Chip(props: { label: string; card: ChipInfo | null }) {
  return (
    <Show when={props.card}>
      {(card) => (
        <span class="tl flex items-center gap-1 text-xs max-xl:hidden">
          <span title={props.label}>{card().name}</span>
          <InfoPopover label={`${props.label}: ${card().name}`}>
            <h2 class="h2 mb-1 text-base">
              {props.label}: {card().name}
            </h2>
            <For each={card().lines}>{(line) => <p class="t1 mb-1.5">{line}</p>}</For>
          </InfoPopover>
        </span>
      )}
    </Show>
  );
}

/** One player's half, facing the centre. The right one is mirrored. */
function PlayerSide(props: {
  player: PlayerInfo;
  active: boolean;
  onScoring(): void;
  mirrored?: boolean;
}) {
  return (
    <div
      class={[
        "side min-w-0 items-center gap-3 px-3 max-md:gap-1.5 max-md:px-1.5",
        props.active ? "on" : "off",
        props.mirrored ? "flex-row-reverse text-right" : "justify-end text-left",
      ]}
    >
      <span class="max-lg:hidden">
        <Avatar name={props.player.name} size="small" />
      </span>
      <div class="flex min-w-0 flex-col leading-tight">
        <span class="x t0 truncate text-sm font-bold max-md:text-[11px]">{props.player.name}</span>
        <span class="tl truncate text-xs max-md:hidden">{props.player.list}</span>
      </div>
      <button
        type="button"
        class="num t0 cursor-pointer text-lg font-bold hover:underline max-md:text-sm"
        aria-haspopup="dialog"
        aria-label={`${props.player.name}: ${props.player.vp ?? "—"} VP, show scoring`}
        title="Show scoring"
        onClick={() => props.onScoring()}
      >
        {props.player.vp ?? "—"}
        <span class="cap tl ml-1 !text-[8px]">VP</span>
      </button>
      <Show when={props.active}>
        <span
          class="bg-ehi size-2 flex-none rounded-full max-md:sr-only"
          role="img"
          aria-label="Active"
        />
      </Show>
    </div>
  );
}
