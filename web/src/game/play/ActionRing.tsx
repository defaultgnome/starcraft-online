// The selected Unit's Actions as a ring of petals around it on the board, or around where a staged
// Deploy sets it (a dock at the bottom edge for a Unit in Reserves with no spot yet), and the pick
// card that floats beside the ring. Also the check above a Unit losing Models.
import { createMemo, For, Show } from "solid-js";
import { byId } from "../../data/ids";
import type { ActionKind, GameView } from "../../gen/engine";
import { Icon } from "../../ui/Icon";
import type { IconName } from "../../ui/icons";
import type { BoardModel } from "../board/board-state";
import { openUnitInfo, unitInfoOpenFor } from "../UnitInfo";
import type { UnitModel } from "../view-model";
import { action_labels, isPath } from "./action-words";
import { AbilityPicker } from "./AbilityPicker";
import { asksAction, passLabel } from "./decision";
import { FormationControls } from "./FormationControls";
import { PickMenu } from "./PickMenu";
import { usePetalKeys } from "./play-keys";
import type { FireTarget, Play } from "./play-state";
import {
  type Anchor,
  badgeSpot,
  cardSpot,
  card_w_px,
  deployAnchor,
  dockLayout,
  type Petal,
  petalsOf,
  type RingLayout,
  ringLayout,
  ringedModels,
} from "./ring-layout";

const ability_petals = {
  unit: { label: "Unit Ability", icon: "ability" },
  card: { label: "Tactical cards", icon: "cards" },
} as const;

const petal_class = "fr pointer-events-auto absolute grid size-10 place-items-center rounded-full";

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
  /** A Unit's info model, for the ⓘ petal. */
  unitModel: (unit: number) => UnitModel | undefined;
}

export function ActionRing(props: RingProps) {
  return (
    <>
      <Show when={props.board.selected() !== null}>
        <Ring {...props} />
      </Show>
      <CasualtyCheck {...props} />
    </>
  );
}

/** Once enough Models are picked, a check above their Unit removes them. */
function CasualtyCheck(props: RingProps) {
  const spot = () => {
    const decision = props.play.decision();
    if (decision === null || !("casualties" in decision)) return null;
    if (!props.play.yours() || !props.play.confirmable() || props.board.gripping()) return null;
    const unit = byId(props.view.units, decision.casualties.unit);
    const models = ringedModels(unit?.models ?? [], null) ?? [];
    return badgeSpot(models, props.board.camera(), props.board.size());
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

/** The armed Action's petal; `null` when none is armed. */
function armedPetal(play: Play): Petal | null {
  const action = play.action();
  if (action === null) return null;
  if (action !== "ability") return { kind: "action", action };
  const source = play.abilitySource();
  return source === null ? null : { kind: "ability", source };
}

/** A path's Leading Model is down, so the others may be placed for you. */
function canCohere(play: Play): boolean {
  const action = play.action();
  return play.formationShown() && play.committed() && action !== null && isPath(action);
}

/** What the ring shows and where, from the play state and the camera. */
function ringState(props: RingProps) {
  const model = () => {
    const unit = props.board.selected();
    return unit === null ? undefined : props.unitModel(unit);
  };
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
      sources: props.play.abilitySources(),
      acting: acting(),
      ending: acting() && isUnitTurn(),
      picking: picking(),
      info: model() !== undefined,
      armed: armedPetal(props.play),
      coherency: canCohere(props.play),
    }),
  );
  const anchor = createMemo((last: Anchor | null | undefined): Anchor | null =>
    deployAnchor(last ?? null, {
      unit: props.board.selected(),
      ghost: props.board.deployPick()?.ghost ?? props.play.endGhost(),
      passing: props.play.armed({ kind: "pass" }),
    }),
  );
  // `null`: nothing to place petals round (no petals, or the Unit is off the board).
  const layout = createMemo((): RingLayout | null => {
    const size = props.board.size();
    const count = petals().length;
    // Read before any early return, so no spot is missed.
    const spot = anchor();
    if (count === 0 || size.width === 0) return null;
    const observer = props.board.observer();
    const unit = observer === null ? undefined : byId(props.view.units, observer);
    const models = ringedModels(unit?.models ?? [], spot);
    if (models === null) return dockLayout(size, count);
    const ring = ringLayout(models, props.board.camera(), size, count);
    return ring === "dock" ? dockLayout(size, count) : ring;
  });
  return { model, acting, picking, petals, layout };
}

function Ring(props: RingProps) {
  const { model, acting, picking, petals, layout } = ringState(props);
  let root: HTMLDivElement | undefined;
  const press = (petal: Petal, from: Element) => {
    const found = model();
    if (petal.kind === "info") return found && openUnitInfo(found, from);
    if (petal.kind === "coherency") return props.play.autoCoherency();
    const target = targetOf(petal);
    if (target !== null) props.play.fire(target);
  };
  usePetalKeys((index) => {
    const petal = petals()[index];
    const button = root?.querySelectorAll("button[data-petal]")[index];
    // Petals are hidden while gripping, and so are their keys.
    if (petal !== undefined && button !== undefined) press(petal, button);
  });

  const showsCard = () =>
    acting() &&
    picking() === null &&
    (props.play.ability() !== null ||
      props.play.menu() !== null ||
      props.play.formationShown() ||
      (props.play.preview().lines.length > 0 && props.play.readout() === null));
  // The card stays while panning or when the Unit is off the board: it holds picks only it has.
  const cardBox = () => {
    const size = props.board.size();
    return layout()?.box ?? dockLayout(size, Math.max(petals().length, 1)).box;
  };

  return (
    <div ref={root} class="pointer-events-none absolute inset-0 z-10">
      <Show when={!props.board.gripping() ? layout() : null}>
        {(spot) => (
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
        )}
      </Show>
      <Show when={showsCard()}>
        <PickCard play={props.play} spot={cardSpot(cardBox(), props.board.size())} />
      </Show>
      {/* The readout at the ghost says it to the eye; this says it to a screen reader, with
          or without the card. */}
      <div role="status" class="sr-only">
        <For each={props.play.readout()?.lines ?? []}>{(line) => <p>{line}</p>}</For>
      </div>
    </div>
  );
}

function targetOf(petal: Petal): FireTarget | null {
  if (petal.kind === "action") return { kind: "action", action: petal.action };
  if (petal.kind === "pass") return { kind: "pass" };
  if (petal.kind === "ability") return { kind: "ability", source: petal.source };
  if (petal.kind === "entry") return { kind: "entry", entry: petal.entry };
  return null;
}

function PetalButton(props: {
  petal: Petal;
  at: { x: number; y: number } | undefined;
  play: Play;
  onPress: (petal: Petal, from: Element) => void;
}) {
  let button: HTMLButtonElement | undefined;
  const target = () => targetOf(props.petal);
  const info = () => props.petal.kind === "info";
  // Info and Auto coherency act at once: they arm nothing.
  const plain = () => info() || props.petal.kind === "coherency";
  const label = () => {
    const petal = props.petal;
    if (petal.kind === "action") return action_labels[petal.action];
    if (petal.kind === "ability") return ability_petals[petal.source].label;
    if (petal.kind === "pass") {
      const decision = props.play.decision();
      return (decision !== null && passLabel(decision)) || "End activation";
    }
    if (petal.kind === "entry") return petal.entry.label;
    return petal.kind === "coherency" ? "Auto coherency" : "Unit info";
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
    if (petal.kind === "ability") return ability_petals[petal.source].icon;
    if (petal.kind === "coherency") return "models";
    return petal.kind === "pass" ? "check" : "info";
  };
  return (
    <Show when={props.at}>
      {(at) => (
        <button
          ref={button}
          type="button"
          data-petal
          data-option={plain() ? undefined : ""}
          class={[
            petal_class,
            { "is-sel animate-pulse": armed() && !ready() && !waiting(), "is-sel": ready() },
            // The first click on End activation must be hard to miss: the next one sends.
            { "[filter:drop-shadow(0_0_10px_var(--ehi))]": props.petal.kind === "pass" && armed() },
          ]}
          style={{ left: `${at().x - 20}px`, top: `${at().y - 20}px` }}
          aria-pressed={plain() ? undefined : armed() ? "true" : "false"}
          aria-expanded={info() ? (unitInfoOpenFor(button) ? "true" : "false") : undefined}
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
      <FormationControls play={props.play} />
      {/* With a readout at the ghost, the ring's own status region says the lines. */}
      <div role="status" class="tl text-xs empty:hidden">
        <For each={props.play.readout() === null ? props.play.preview().lines : []}>
          {(line) => <p>{line}</p>}
        </For>
      </div>
    </div>
  );
}
