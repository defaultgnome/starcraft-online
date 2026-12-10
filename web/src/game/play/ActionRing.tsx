// The selected Unit's Actions as a ring of petals around it on the board (a dock at the bottom
// edge for a Unit in Reserves), and the pick card that floats beside the ring.
import { createMemo, For, Show } from "solid-js";
import { byId } from "../../data/ids";
import { useEngine } from "../../engine/use-engine";
import type { ContentData } from "../../gen/data";
import type { ActionKind, GameView } from "../../gen/engine";
import { Icon } from "../../ui/Icon";
import type { IconName } from "../../ui/icons";
import type { BoardModel } from "../board/board-state";
import { supplyReport } from "../supply-report";
import { openUnitInfo } from "../UnitInfo";
import { type PlayerInfo, sidesOf, type UnitModel } from "../view-model";
import { action_labels } from "./action-words";
import { AbilityPicker } from "./AbilityPicker";
import { asksAction, passLabel } from "./decision";
import { PickMenu } from "./PickMenu";
import { usePetalKeys } from "./play-keys";
import type { FireTarget, Play } from "./play-state";
import { cardSpot, card_w_px, dockLayout, type Petal, petalsOf, ringLayout } from "./ring-layout";

const action_icons: Record<ActionKind, IconName> = {
  deploy: "deploy",
  move: "move",
  disengage: "disengage",
  hold: "hold",
  run: "run",
  ranged_attack: "ranged-attack",
  charge: "charge",
  close_ranks: "hold",
  close_combat_attack: "close-combat",
  sabotage: "sabotage",
  gather: "gather",
  ability: "ability",
};

interface RingProps {
  play: Play;
  board: BoardModel;
  view: GameView;
  content: ContentData;
  players: [PlayerInfo, PlayerInfo];
}

export function ActionRing(props: RingProps) {
  return <Show when={props.board.selected()}>{(unit) => <Ring {...props} unit={unit()} />}</Show>;
}

/** What the ring shows and where, from the play state and the camera. */
function ringState(props: RingProps & { unit: number }) {
  const { engine } = useEngine();
  const sides = createMemo(() => {
    const [first, second] = props.players;
    const cards: [typeof first.cards, typeof second.cards] = [first.cards, second.cards];
    return sidesOf(props.view, props.content, supplyReport(engine(), props.view), cards, []);
  });
  const model = (): UnitModel | undefined =>
    sides()
      .flatMap((side) => Object.values(side.groups).flat())
      .find((each) => each.id === props.unit);

  const top = () => props.play.decision();
  const isUnitTurn = () => {
    const decision = top();
    return decision !== null && "unit_turn" in decision;
  };
  const acting = () => {
    const decision = top();
    return props.play.yours() && decision !== null && asksAction(decision);
  };
  // The abilities, while one is yet to be picked: they replace the Actions.
  const picking = () =>
    props.play.action() === "ability" && props.play.ability() === null
      ? (props.play.menu()?.rows[0] ?? null)
      : null;
  const petals = createMemo(() =>
    petalsOf({
      actions: props.play.actions(),
      acting: acting(),
      ending: acting() && isUnitTurn(),
      picking: picking(),
      info: model() !== undefined,
    }),
  );
  const layout = createMemo(() => {
    const size = props.board.size();
    const count = petals().length;
    if (count === 0 || size.width === 0) return null;
    const observer = props.board.observer();
    if (observer === null) return dockLayout(size, count);
    const unit = byId(props.view.units, observer);
    const models = (unit?.models ?? []).map((each) => ({
      position: each.position,
      radius: each.base.circle.radius,
    }));
    return ringLayout(models, props.board.camera(), size, count);
  });
  return { model, acting, picking, petals, layout };
}

function Ring(props: RingProps & { unit: number }) {
  const { model, acting, picking, petals, layout } = ringState(props);
  let root: HTMLDivElement | undefined;
  const press = (petal: Petal, from: Element) => {
    const found = model();
    if (petal.kind === "info") return found && openUnitInfo(found, from);
    const target = targetOf(petal);
    if (target !== null) props.play.fire(target);
  };
  usePetalKeys((index) => {
    const petal = petals()[index];
    if (petal !== undefined && root !== undefined) press(petal, root);
  });

  const showsCard = () =>
    acting() &&
    picking() === null &&
    (props.play.ability() !== null ||
      props.play.menu() !== null ||
      props.play.preview().lines.length > 0);

  return (
    <div ref={root} class="pointer-events-none absolute inset-0 z-10">
      <Show when={!props.board.gripping() ? layout() : null}>
        {(spot) => (
          <>
            <For each={petals()} keyed={false}>
              {(petal, index) => (
                <PetalButton
                  petal={petal()}
                  at={spot().petals[index]}
                  play={props.play}
                  onPress={press}
                />
              )}
            </For>
            <Show when={showsCard()}>
              <PickCard play={props.play} spot={cardSpot(spot().box, props.board.size())} />
            </Show>
          </>
        )}
      </Show>
    </div>
  );
}

function targetOf(petal: Petal): FireTarget | null {
  if (petal.kind === "action") return { kind: "action", action: petal.action };
  if (petal.kind === "pass") return { kind: "pass" };
  if (petal.kind === "entry") return { kind: "entry", entry: petal.entry };
  return null;
}

function PetalButton(props: {
  petal: Petal;
  at: { x: number; y: number } | undefined;
  play: Play;
  onPress: (petal: Petal, from: Element) => void;
}) {
  const target = () => targetOf(props.petal);
  const label = () => {
    const petal = props.petal;
    if (petal.kind === "action") return action_labels[petal.action];
    if (petal.kind === "pass") {
      const decision = props.play.decision();
      return (decision !== null && passLabel(decision)) || "End activation";
    }
    if (petal.kind === "entry") return petal.entry.label;
    return "Unit info";
  };
  const armed = () => {
    const found = target();
    return found !== null && props.play.armed(found);
  };
  const ready = () => {
    const found = target();
    return found !== null && props.play.ready(found);
  };
  const waiting = () => armed() && props.play.pending();
  const icon = (): IconName => {
    const petal = props.petal;
    if (petal.kind === "action") return action_icons[petal.action];
    return petal.kind === "pass" ? "end-turn" : "info";
  };
  return (
    <Show when={props.at}>
      {(at) => (
        <button
          type="button"
          data-option
          class={[
            "fr pointer-events-auto absolute grid size-10 place-items-center rounded-full",
            { "is-sel animate-pulse": armed() && !ready() && !waiting(), "is-sel": ready() },
          ]}
          style={{ left: `${at().x - 20}px`, top: `${at().y - 20}px` }}
          aria-pressed={armed() ? "true" : "false"}
          aria-label={label()}
          title={ready() ? `Click again to ${label()}` : label()}
          onClick={(event) => props.onPress(props.petal, event.currentTarget)}
        >
          <Show
            when={!waiting()}
            fallback={
              <span class="border-e1 border-t-ehi size-5 animate-spin rounded-full border-2" />
            }
          >
            <Show
              when={props.petal.kind !== "entry"}
              fallback={
                <span class="text-xs font-semibold uppercase">
                  {(props.petal.kind === "entry" ? props.petal.entry.label : "").slice(0, 2)}
                </span>
              }
            >
              <Icon name={ready() ? "check" : icon()} size={20} />
            </Show>
          </Show>
        </button>
      )}
    </Show>
  );
}

/** The ability's words, the pick's entries and what the engine says about the staged Action. */
function PickCard(props: { play: Play; spot: ReturnType<typeof cardSpot> }) {
  return (
    <div
      class="panel pointer-events-auto absolute flex flex-col gap-2 overflow-y-auto p-3"
      style={{
        width: `${card_w_px}px`,
        left: `${props.spot.x}px`,
        "max-height": `${props.spot.room}px`,
        ...(props.spot.side === "below"
          ? { top: `${props.spot.at}px` }
          : { bottom: `${props.spot.at}px` }),
      }}
    >
      <AbilityPicker ability={props.play.ability()} />
      <PickMenu play={props.play} />
      <div role="status" class="tl text-xs empty:hidden">
        <For each={props.play.preview().lines}>{(line) => <p>{line}</p>}</For>
      </div>
    </div>
  );
}
