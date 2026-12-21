// The DOM half of the game screen. Desktop: the HUD row over panel | board | panel, no site
// header. Phone: the board fills, and each side opens as a bottom sheet.
import type { JSX } from "@solidjs/web";
import { createEffect, createMemo, createSignal, Show } from "solid-js";
import { useEngine } from "../engine/use-engine";
import type { ContentData } from "../gen/data";
import type { GameView } from "../gen/engine";
import { Button } from "../ui/Button";
import { seatOf } from "./board/board-palette";
import { BoardSlot } from "./BoardSlot";
import { MatchBar } from "./MatchBar";
import { Sheet } from "./Sheet";
import { SideContent, type SideTab, SideTabs } from "./SideContent";
import { SidePanel } from "./SidePanel";
import { Supply } from "./Supply";
import { supplyReport } from "./supply-report";
import { UnitInfoHost } from "./UnitInfo";
import type { UnitPicking } from "./UnitsView";
import {
  type PlayerInfo,
  reactionNamed,
  seatsLeftToRight,
  type SideModel,
  sidesOf,
  type UnitModel,
} from "./view-model";

type Seat = 0 | 1;

export interface GameScreenProps {
  view: GameView;
  content: ContentData;
  /** In seat order. */
  players: [PlayerInfo, PlayerInfo];
  /** The board canvas. */
  board?: JSX.Element;
  /** Over the board: the dice tray. */
  overlay?: JSX.Element;
  /** Over the board, in its px: the action ring, given the lookup of a Unit's info model. */
  ring?: (unitModel: (unit: number) => UnitModel | undefined) => JSX.Element;
  /** Over the board, in its px: the Unit tooltip, given the same lookup. */
  tooltip?: (unitModel: (unit: number) => UnitModel | undefined) => JSX.Element;
  /** The viewer's seat, on the right; `null` for a spectator. Default: seat 0. */
  you?: number | null;
  /** In the ≡ menu: Scoring, Save, Concede. */
  actions?: JSX.Element;
  /** A line under the match bar: the result, the play-on offer. */
  notice?: JSX.Element;
  /** Over the board's bottom edge: prompts and the play buttons. */
  controls?: JSX.Element;
  /** The Unit whose row is marked. */
  selected?: number | null;
  /** A tap on a Unit's row. */
  onUnit?: (unit: number) => void;
  /** The Unit ringed on the board, and the rows' way to ring one. */
  hovered?: number | null;
  onHover?: (unit: number | null) => void;
  /** What the viewer still owes for the ability they aim, e.g. "2 CP". */
  paying?: string | null;
  /** The viewer's held cards whose ability they may use now, and a click to use one. */
  usableCards?: number[];
  onCard?: (held: number) => void;
}

function ringOf(props: GameScreenProps, sides: () => [SideModel, SideModel]) {
  return props.ring?.((unit) => unitIn(sides(), unit));
}

function missionOf(props: GameScreenProps) {
  return props.content.mission_cards.find((each) => each.id === props.view.mission);
}

function unitIn(sides: [SideModel, SideModel], unit: number): UnitModel | undefined {
  return sides
    .flatMap((side) => Object.values(side.groups).flat())
    .find((each) => each.id === unit);
}

function foldedPanels() {
  const [folded, setFolded] = createSignal<readonly [boolean, boolean]>([false, false]);
  const fold = (seat: Seat, collapsed: boolean) =>
    setFolded(([first, second]) => (seat === 0 ? [collapsed, second] : [first, collapsed]));
  return [folded, fold] as const;
}

/**
 * Which tab each side shows. Owing a cost shows the viewer's own cards, once
 * per prompt, so a player who then looks at Units is left there.
 */
function sideTabs(props: GameScreenProps) {
  const [tabs, setTabs] = createSignal<readonly [SideTab, SideTab]>(["units", "units"]);
  const swap = (seat: Seat, tab: SideTab) =>
    setTabs(([first, second]) => (seat === 0 ? [tab, second] : [first, tab]));
  const payingSeat = (seat: Seat) => (props.you === seat ? (props.paying ?? null) : null);
  createEffect(
    () => (props.paying != null && (props.you === 0 || props.you === 1) ? props.you : null),
    (seat) => {
      if (seat !== null) swap(seat, "cards");
    },
  );
  // Only the viewer's own cards can be used.
  const usableSeat = (seat: Seat) => (props.you === seat ? props.usableCards : undefined);
  const cardSeat = (seat: Seat) => (props.you === seat ? props.onCard : undefined);
  const [folded, fold] = foldedPanels();
  return { tabs, swap, payingSeat, usableSeat, cardSeat, folded, fold };
}

export function GameScreen(props: GameScreenProps) {
  const { engine } = useEngine();
  const supply = createMemo(() => supplyReport(engine(), props.view));
  const named = createMemo(() => reactionNamed(engine(), props.view));
  const sides = createMemo(() => {
    const [first, second] = props.players;
    return sidesOf(props.view, props.content, supply(), [first.cards, second.cards], named());
  });
  const { tabs, swap, payingSeat, usableSeat, cardSeat, folded, fold } = sideTabs(props);
  const [sheet, setSheet] = createSignal<Seat | null>(null);

  const order = () => seatsLeftToRight(props.you);
  const panel = (at: "left" | "right") => {
    const seat = () => order()[at === "left" ? 0 : 1];
    return (
      <SidePanel
        class="hidden md:flex"
        at={at}
        colour={seatOf(props.view.players?.[seat()]?.colour ?? null, seat())}
        player={props.players[seat()]}
        side={sides()[seat()]}
        tab={tabs()[seat()]}
        paying={payingSeat(seat())}
        usableCards={usableSeat(seat())}
        onCard={cardSeat(seat())}
        onTab={(tab) => swap(seat(), tab)}
        collapsed={folded()[seat()]}
        onCollapse={(collapsed) => fold(seat(), collapsed)}
        selected={props.selected}
        onSelect={props.onUnit}
        hovered={props.hovered}
        onHover={props.onHover}
      />
    );
  };

  const sheetButton = (seat: () => Seat, label: string) => (
    <SheetButton
      label={props.you === null ? props.players[seat()].name : label}
      open={sheet() === seat()}
      onClick={() => setSheet(toggled(sheet(), seat()))}
    />
  );

  return (
    <main class="flex h-dvh w-full flex-col gap-1.5 p-1.5 max-md:p-2">
      <h1 class="sr-only">Game</h1>
      <UnitInfoHost />
      <MatchBar
        view={props.view}
        players={props.players}
        active={[sides()[0].active, sides()[1].active]}
        order={order()}
        supply_pool={supply() ? (supply()?.pool ?? "∞") : null}
        mission={missionOf(props)}
        actions={props.actions}
      />
      {props.notice}
      <div class="flex min-h-0 flex-1 gap-1.5">
        {panel("left")}
        <BoardSlot
          overlay={props.overlay}
          ring={ringOf(props, sides)}
          tooltip={props.tooltip?.((unit) => unitIn(sides(), unit))}
          controls={props.controls}
        >
          {props.board}
        </BoardSlot>
        {panel("right")}
      </div>
      <div class="grid flex-none grid-cols-2 gap-2 pb-[env(safe-area-inset-bottom)] md:hidden">
        {sheetButton(() => order()[0], "Opponent")}
        {sheetButton(() => order()[1], "You")}
      </div>
      <Show when={sheet() !== null}>
        <PhoneSheet
          player={props.players[sheet() ?? 0]}
          side={sides()[sheet() ?? 0]}
          tab={tabs()[sheet() ?? 0]}
          paying={payingSeat(sheet() ?? 0)}
          usableCards={usableSeat(sheet() ?? 0)}
          onCard={cardSeat(sheet() ?? 0)}
          onTab={(tab) => swap(sheet() ?? 0, tab)}
          selected={props.selected}
          onSelect={props.onUnit}
          onClose={() => setSheet(null)}
        />
      </Show>
    </main>
  );
}

/** A side on a phone. It covers the board, so picking a Unit closes it. */
function PhoneSheet(
  props: UnitPicking & {
    player: PlayerInfo;
    side: SideModel;
    tab: SideTab;
    paying?: string | null;
    usableCards?: number[];
    onCard?: (held: number) => void;
    onTab(tab: SideTab): void;
    onClose(): void;
  },
) {
  return (
    <Sheet title={`${props.player.name} · ${props.player.list}`} onClose={props.onClose}>
      <Supply side={props.side} />
      <SideTabs tab={props.tab} onTab={props.onTab} />
      <SideContent
        side={props.side}
        tab={props.tab}
        paying={props.paying}
        usableCards={props.usableCards}
        // The sheet covers the board, so using a card closes it.
        onCard={(held) => {
          props.onCard?.(held);
          props.onClose();
        }}
        selected={props.selected}
        onSelect={(unit) => {
          props.onSelect?.(unit);
          props.onClose();
        }}
      />
    </Sheet>
  );
}

function SheetButton(props: { label: string; open: boolean; onClick(): void }) {
  return (
    <Button
      size="small"
      class={["!h-11", props.open ? "ring-ehi ring-1" : ""].join(" ")}
      onClick={props.onClick}
    >
      {props.label}
      <span class="sr-only">{props.open ? " (open)" : ""}</span>
    </Button>
  );
}

function toggled(open: Seat | null, seat: Seat): Seat | null {
  return open === seat ? null : seat;
}
