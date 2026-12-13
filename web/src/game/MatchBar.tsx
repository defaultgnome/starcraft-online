import type { JSX } from "@solidjs/web";
import { For, Show } from "solid-js";
import type { GameView } from "../gen/engine";
import { Avatar } from "../ui/Avatar";
import { Icon } from "../ui/Icon";
import { InfoPopover } from "../ui/InfoPopover";
import { GameMenu } from "./GameMenu";
import { type ChipInfo, formatClock, type PlayerInfo, phase_labels } from "./view-model";

/** The one HUD row: ≡ menu, player, the round in the middle, player. */
export function MatchBar(props: {
  view: GameView;
  players: [PlayerInfo, PlayerInfo];
  active: [boolean, boolean];
  /** The Supply Pool; "∞" is unlimited, null is not yet known. */
  supply_pool: number | "∞" | null;
  /** The Mission and Deployment Cards' names, once set. */
  mission: ChipInfo | null;
  deployment: ChipInfo | null;
  /** In the ≡ menu, above Settings: Scoring, Save, Concede. */
  actions?: JSX.Element;
}) {
  // One clock: the active player's.
  const timer = () => props.players[props.active[1] ? 1 : 0].timer_ms;
  return (
    // biome-ignore lint/a11y/useSemanticElements: fieldset brings its own layout
    <div class="panel flex h-12 flex-none items-stretch" role="group" aria-label="Match status">
      <GameMenu>{props.actions}</GameMenu>
      <PlayerSide player={props.players[0]} active={props.active[0]} />
      <div
        class={[
          "border-e1 flex flex-none items-center gap-3 border-x px-4 whitespace-nowrap",
          "max-md:gap-2 max-md:px-2",
        ]}
      >
        <span class="h2 text-sm max-md:text-xs">Round {props.view.round}</span>
        <span class="t1 text-xs font-semibold max-md:text-[10px]">
          {phase_labels[props.view.phase]}
        </span>
        <Chip label="Mission" card={props.mission} />
        <Chip label="Deployment" card={props.deployment} />
        <span class="tl text-xs max-lg:hidden">
          Pool <span class="num text-[13px]">{props.supply_pool ?? "—"}</span>
        </span>
        <span class="flex items-center gap-1.5">
          <span class="tl max-md:hidden">
            <Icon name="timer" size={14} />
          </span>
          <span class="num text-sm" role="timer" aria-label="Clock">
            {formatClock(timer())}
          </span>
        </span>
      </div>
      <PlayerSide player={props.players[1]} active={props.active[1]} mirrored />
    </div>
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
            <CardInfo label={props.label} card={card()} />
          </InfoPopover>
        </span>
      )}
    </Show>
  );
}

/** What a card's popover shows: its name and its text. */
export function CardInfo(props: { label: string; card: ChipInfo }) {
  return (
    <>
      <h2 class="h2 mb-1 text-base">
        {props.label}: {props.card.name}
      </h2>
      <For each={props.card.lines}>
        {(line) => <p class="t1 mb-1.5 whitespace-pre-line">{line}</p>}
      </For>
    </>
  );
}

/** One player's half, facing the centre. Seat 1 is mirrored. */
function PlayerSide(props: { player: PlayerInfo; active: boolean; mirrored?: boolean }) {
  return (
    <div
      class={[
        "side min-w-0 items-center gap-3 px-3 max-md:gap-1.5 max-md:px-2",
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
      <span class="num t0 text-lg font-bold max-md:text-sm">
        {props.player.vp ?? "—"}
        <span class="cap tl ml-1 !text-[8px]">VP</span>
      </span>
      <Show when={props.active}>
        <span class="bg-ehi size-2 flex-none rounded-full" role="img" aria-label="Active" />
      </Show>
    </div>
  );
}
