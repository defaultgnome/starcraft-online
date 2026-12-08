// The DOM half of the game screen. Desktop: match bar over panel | board | panel. Phone: the
// board fills, and each side opens as a bottom sheet.
import type { JSX } from "@solidjs/web";
import { createMemo, createSignal, Show } from "solid-js";
import { useEngine } from "../engine/use-engine";
import type { ContentData } from "../gen/data";
import type { GameView } from "../gen/engine";
import { Button } from "../ui/Button";
import { BoardSlot } from "./BoardSlot";
import { MatchBar } from "./MatchBar";
import { Sheet } from "./Sheet";
import { SideContent, type SideTab } from "./SideContent";
import { SidePanel } from "./SidePanel";
import { Supply } from "./Supply";
import { SwapButton } from "./SwapButton";
import { supplyReport } from "./supply-report";
import { type PlayerInfo, sidesOf } from "./view-model";

type Seat = 0 | 1;

export interface GameScreenProps {
  view: GameView;
  content: ContentData;
  /** In seat order: seat 0 is the left side. */
  players: [PlayerInfo, PlayerInfo];
  /** The board canvas. */
  board?: JSX.Element;
  /** The viewer's seat, `null` for a spectator. Default: seat 0. */
  you?: number | null;
  /** A line under the match bar: the result, the play-on offer. */
  notice?: JSX.Element;
  /** Under the board: prompts and the play buttons. */
  controls?: JSX.Element;
}

export function GameScreen(props: GameScreenProps) {
  const { engine } = useEngine();
  const supply = createMemo(() => supplyReport(engine(), props.view));
  const sides = createMemo(() => {
    const [first, second] = props.players;
    return sidesOf(props.view, props.content, supply(), [first.cards, second.cards]);
  });
  const [tabs, setTabs] = createSignal<readonly [SideTab, SideTab]>(["cards", "cards"]);
  const [sheet, setSheet] = createSignal<Seat | null>(null);
  const swap = (seat: Seat, tab: SideTab) =>
    setTabs(([first, second]) => (seat === 0 ? [tab, second] : [first, tab]));

  const panel = (seat: Seat) => (
    <SidePanel
      class="hidden w-60 flex-none md:flex lg:w-75"
      player={props.players[seat]}
      side={sides()[seat]}
      tab={tabs()[seat]}
    />
  );
  const swapButton = (seat: Seat) => (
    <SwapButton
      tab={tabs()[seat]}
      player={props.players[seat].name}
      onSwap={(tab) => swap(seat, tab)}
    />
  );

  const near = (): Seat => (props.you === 1 ? 1 : 0);
  const far = (): Seat => (near() === 0 ? 1 : 0);
  const sheetButton = (seat: () => Seat, label: string) => (
    <SheetButton
      label={props.you === null ? props.players[seat()].name : label}
      open={sheet() === seat()}
      onClick={() => setSheet(toggled(sheet(), seat()))}
    />
  );

  return (
    <main
      class={[
        "flex h-dvh w-full flex-col gap-3.5 px-4 pt-3.5 pb-4 max-md:gap-2 max-md:p-2",
        "md:h-[calc(100dvh-72px)] md:min-h-172",
      ]}
    >
      <h1 class="sr-only">Game</h1>
      <MatchBar
        view={props.view}
        players={props.players}
        active={[sides()[0].active, sides()[1].active]}
        supply_pool={supply()?.pool ?? null}
      />
      {props.notice}
      <div class="flex min-h-0 flex-1 gap-4">
        {panel(0)}
        <div class="flex min-w-0 flex-1 flex-col gap-3">
          <BoardSlot>{props.board}</BoardSlot>
          {props.controls}
          <div class="hidden flex-none justify-between gap-4 md:flex">
            {swapButton(0)}
            {swapButton(1)}
          </div>
        </div>
        {panel(1)}
      </div>
      <div class="grid flex-none grid-cols-2 gap-2 pb-[env(safe-area-inset-bottom)] md:hidden">
        {sheetButton(near, "You")}
        {sheetButton(far, "Opponent")}
      </div>
      <Show when={sheet() !== null}>
        <Sheet
          title={`${props.players[sheet() ?? 0].name} · ${props.players[sheet() ?? 0].list}`}
          onClose={() => setSheet(null)}
        >
          <Supply side={sides()[sheet() ?? 0]} />
          <div class="flex justify-end">{swapButton(sheet() ?? 0)}</div>
          <SideContent side={sides()[sheet() ?? 0]} tab={tabs()[sheet() ?? 0]} />
        </Sheet>
      </Show>
    </main>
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
