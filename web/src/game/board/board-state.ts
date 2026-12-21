// The board's model: what is picked, what the engine says about it, and the camera.
import { byId } from "../../data/ids";
import { createEffect, createMemo, createSignal } from "solid-js";
import type { Answer } from "../../engine/answer";
import type { Engine } from "../../engine/engine";
import type { DeploymentCard } from "../../gen/data";
import type {
  Base,
  BlastCover,
  DeployReach,
  Deploying,
  DeploymentCardId,
  GameView,
  Measure,
  Move,
  Point,
  PointAim,
  Reach,
  Segment,
  Shading,
  Unit,
  Zone,
} from "../../gen/engine";
import { fitViewport, pan, toWorld, type Viewport, zoomAt } from "../../maps/page/viewport";
import { tools } from "../tools";
import { deployedUnits, selectableUnits, terrainAt } from "./battlefield";
import { type Marks, no_marks } from "./damage";
import type { Glide } from "./glide";
import {
  type FollowerAim,
  followerShadingOf,
  pointShadingOf,
  type HandPlaced,
  type MovePreview,
  measureOf,
  deployShadingOf,
  previewOf,
  shadingOf,
  shownShading,
  type Sight,
  sightOf,
} from "./board-queries";
import {
  type Effect,
  type GestureContext,
  type GestureEvent,
  gestureStep,
  idle,
  type LeadingModelDrag,
  type RulerEnds,
  type ScreenPoint,
} from "./gestures";
import { modelAt } from "./hit";
import { rulerLength } from "./ruler";
import { draftOnTop, ownInReserves, zonesDrawn, zonesShown } from "./zones";

export type { MovePreview, Sight } from "./board-queries";
export type { LeadingModelDrag } from "./gestures";

export interface BoardOptions {
  /** Read reactively. */
  view: () => GameView;
  engine: () => Engine | null;
  /** Why the engine did not load. */
  engine_error?: () => string | null;
  /** The label drawn by a Unit: its profile name from Content Data. */
  name: (unit: Unit) => string;
  /** A tap on the board: the Unit under it, or null for empty board. Default: select it. */
  onTap?: (unit: number | null, world: Point) => void;
  /** A drag that started on a Model of a Unit `draggable` allows. `to` is integer, clamped. */
  onLeadingModelDrag?: (drag: LeadingModelDrag) => void;
  /** Which Units a drag may move; others are panned over. Default: none. */
  draggable?: (unit: Unit) => boolean;
  /** Space tapped on the board; held, it pans. */
  onSpaceTap?: () => void;
  /** The Deployment Cards: without them no Zone of Influence is drawn. */
  deployments?: () => readonly DeploymentCard[];
  /** The viewer's seat, for what counts as theirs in Reserves. */
  seat?: () => number | null;
  /** The slide from the view before, drawn while it runs. */
  glide?: () => Glide | null;
  /** The Damage numbers in the air, and each Unit's last Leading Model. */
  marks?: () => Marks;
  /** The Unit Card's Shield, for its damage mark. */
  shield?: (unit: Unit) => number | null;
}

/** Where a pushed-aside token or Unit is to be set: its Base, as it would lie. */
export interface Spot {
  at: Point;
  base: Base;
  facing: number;
  /** It may not be set there. */
  bad?: boolean;
}

/** The Models of a Unit losing some: those that may be picked next, and those picked. */
export interface CasualtyMarks {
  unit: number;
  legal: number[];
  picked: number[];
}

/** The distance beside the ghost of a staged move: lines of text, red when it is refused. */
export interface Readout {
  lines: string[];
  bad: boolean;
}

/** A Deploy being picked: where it may come over, and the spot it goes to. */
export interface DeployPick {
  edges: Segment[];
  /**
   * The Leading Model may end within `distance` (1/100 inch) of `lines`, where it starts, its
   * centre `inset` or more inside the battlefield's edge.
   */
  reach: { lines: Segment[]; distance: number; inset: number } | null;
  /** Where the enemy's Zones of Influence keep the Leading Model's centre out. */
  zones: Zone[];
  ghost: { at: Point; from: Point; base: Base; facing: number; ok: boolean } | null;
}

export interface RulerReading {
  a: Point;
  b: Point;
  /** 1/100 inch, rounded down. */
  length: number;
  /** Set when both ends were on Units: the engine's edge-to-edge reading. */
  measure: Measure | null;
}

export type BoardModel = ReturnType<typeof createBoard>;
export type BoardScene = ReturnType<BoardModel["scene"]>;

/** CSS px left around the battlefield by a fit; clears the slot's corner brackets. */
const fit_margin_px = 24;
/** CSS px around a Model that still count as pointing at it. */
const hover_slop_px = 6;

export function createBoard(options: BoardOptions) {
  const picks = createPicks(options);
  const queries = createQueries(options, picks);
  const camera = createCamera(options);
  const onTap = options.onTap ?? ((unit: number | null) => picks.select(unit));
  // The staged move's ghosts may be grabbed where they are drawn.
  const ghosts = () => ghostUnit(queries.preview(), picks);
  const input = createInput({ ...options, onTap }, camera, ghosts);
  const ruler = createRuler(options, input.ruler_ends);
  const failure = () => {
    const answers = [queries.shading(), queries.preview(), queries.sight(), ruler.measured()];
    const failed = answers.find((answer) => answer.kind === "failed");
    return options.engine_error?.() ?? (failed?.kind === "failed" ? failed.message : null);
  };
  const cardOf = (id: DeploymentCardId | null) =>
    id === null ? undefined : options.deployments?.().find((card) => card.id === id);
  const zones = createMemo(() => {
    const view = options.view();
    const shown = zonesShown({
      tool: tools().zones,
      draft: draftOnTop(view),
      deploy_pick: picks.deployPick() !== null,
      round: view.round,
      own_in_reserves: ownInReserves(view, options.seat?.() ?? null),
    });
    return shown ? zonesDrawn(cardOf(view.deployment), view) : null;
  });
  // The play controller shows the Deployment Card being drafted here.
  const [drafted, showDraft] = createSignal<DeploymentCardId | null>(null);
  const zones_preview = createMemo(() => zonesDrawn(cardOf(drafted()), options.view()));
  const scene = createMemo(() => ({
    ...pickedMarks(picks),
    view: options.view(),
    name: options.name,
    tools: tools(),
    zones: zones(),
    zones_preview: zones_preview(),
    selected: picks.selected(),
    deployPick: picks.deployPick(),
    arriving: picks.arriving(),
    hovered: picks.hovered(),
    able: picks.able(),
    glow: picks.glow(),
    readout: picks.readout(),
    sight_target: picks.sightTarget(),
    shading: queries.shown(),
    preview: queries.preview(),
    sight: queries.sight(),
    ruler: ruler.reading(),
    dragging: input.dragging(),
    glide: options.glide?.() ?? null,
    marks: options.marks?.() ?? no_marks,
    shield: options.shield ?? (() => null),
  }));
  return {
    ...picks,
    ...queries,
    ...camera,
    showDraft,
    ruler: ruler.reading,
    gesture: input.gesture,
    hover: input.hover,
    /** The Unit a pointer at `screen` is over. */
    unitAt: input.unitAt,
    /** The terrain a pointer at `screen` is over. */
    terrainAt: input.terrainAt,
    /** A pan or a Leading Model drag is running. */
    gripping: () => input.panning() || input.dragging() !== null,
    failure,
    scene,
    spaceTap: () => options.onSpaceTap?.(),
  };
}

/** What the picks ring or set down on the board. */
function pickedMarks(picks: ReturnType<typeof createPicks>) {
  return {
    marked: picks.marked(),
    casualties: picks.casualties(),
    blast: picks.blast(),
    spot: picks.spot(),
    ghosts: picks.ghosts(),
  };
}

// What a pick would do, drawn over the board: the Blast Template's cover, what an ability or a
// Displacement would set, the Deploy's edges and ghost, and the staged move's readout.
function createOverlays() {
  const [blast, setBlast] = createSignal<BlastCover | null>(null);
  const [deployPick, setDeployPick] = createSignal<DeployPick | null>(null);
  const [readout, setReadout] = createSignal<Readout | null>(null);
  const [spot, setSpot] = createSignal<Spot | null>(null);
  const [ghosts, setGhosts] = createSignal<Spot[]>([]);
  const [casualties, setCasualties] = createSignal<CasualtyMarks | null>(null);
  return {
    casualties,
    setCasualties: (next: CasualtyMarks | null) => void setCasualties(next),
    blast,
    setBlast: (cover: BlastCover | null) => void setBlast(cover),
    spot,
    setSpot: (next: Spot | null) => void setSpot(next),
    /** The tokens an ability would set, each turned as the player chose. */
    ghosts,
    setGhosts: (next: Spot[]) => void setGhosts(next),
    deployPick,
    setDeployPick: (next: DeployPick | null) => void setDeployPick(next),
    readout,
    setReadout: (next: Readout | null) => void setReadout(next),
  };
}

// What is picked. A selection stands for a Unit on the board or in Reserves; every other pick
// naming a Unit that is not on the board reads as none.
function createPicks(options: BoardOptions) {
  const [selected_raw, select] = createSignal<number | null>(null);
  const [reach_raw, setReach] = createSignal<Reach | null>(null);
  const [draft_raw, setDraft] = createSignal<Move | null>(null);
  const [placed_raw, setPlaced] = createSignal<HandPlaced[]>([]);
  const [target_raw, setSightTarget] = createSignal<number | null>(null);
  const [marked, setMarked] = createSignal<number[]>([]);
  // The Unit the pointer is over on the board, or whose panel row is: one for both.
  const [hovered, setHovered] = createSignal<number | null>(null);
  const [pointer, setPointer] = createSignal<ScreenPoint | null>(null);
  const [able, setAble] = createSignal<number[]>([]);
  const [glow, setGlow] = createSignal<"pulse" | "still">("still");
  createEffect(
    () => tools().line_of_sight,
    () => void setSightTarget(null),
    { defer: true },
  );
  const on_board = createMemo(
    () => new Set(deployedUnits(options.view().units).map((unit) => unit.id)),
  );
  const selectable = createMemo(
    () => new Set(selectableUnits(options.view().units).map((unit) => unit.id)),
  );
  const arrival = createArrival(options, (id) => on_board().has(id));
  const unitId = (id: number | null) => (id !== null && on_board().has(id) ? id : null);
  const ofUnit = <T extends { unit: number }>(pick: T | null) =>
    pick !== null && arrival.here(pick.unit) ? pick : null;
  return {
    ...arrival.read,
    selected: createMemo(() => {
      const id = selected_raw();
      return id !== null && selectable().has(id) ? id : null;
    }),
    /** The selected Unit when it is on the board. */
    observer: createMemo(() => unitId(selected_raw())),
    /** Units ringed as what an Action may name. */
    marked,
    /** The Unit under the pointer, on the board or as a row. */
    hovered: createMemo(() => {
      const id = hovered();
      return id !== null && on_board().has(id) ? id : null;
    }),
    setHovered: (id: number | null) => void setHovered(id),
    /** Where a mouse rests on the board, in its px; null off the board or while gripping. */
    pointer,
    setPointer: (at: ScreenPoint | null) => void setPointer(at),
    /** Own Units that may be picked to activate: they glow. */
    able,
    glow,
    /** Set by the canvas from the effects setting and reduced motion. */
    setGlow: (next: "pulse" | "still") => void setGlow(next),
    setAble: (ids: number[]) => void setAble(ids),
    setMarked: (units: number[]) => void setMarked(units),
    ...createOverlays(),
    select: (id: number | null) => {
      select(id);
      setSightTarget(null);
    },
    reach: createMemo(() => ofUnit(reach_raw())),
    setReach: (reach: Reach | null) => void setReach(reach),
    ...createAim(arrival.here),
    draft: createMemo(() => ofUnit(draft_raw())),
    /** `deploy`: the draft is a Deploy of a Unit in Reserves. */
    setDraft: (draft: Move | null, deploy: Deploying | null = null) => {
      setDraft(draft);
      arrival.setDeploying(draft === null ? null : deploy);
      // Hand placements belong to one draft; stageEnd sets them again after this.
      setPlaced([]);
    },
    /** Followers the player put down by hand for the draft. */
    placed: placed_raw,
    setPlaced: (placed: HandPlaced[]) => void setPlaced(placed),
    sightTarget: createMemo(() => unitId(target_raw())),
    setSightTarget: (id: number | null) => void setSightTarget(id),
  };
}

// A Unit arriving from Reserves has no Models in the view: the board holds a stand-in of it, and
// the Deploy it is staged as.
function createArrival(options: BoardOptions, onBoard: (unit: number) => boolean) {
  const [arriving, setArriving] = createSignal<Unit | null>(null);
  const [deploying, setDeploying] = createSignal<Deploying | null>(null);
  const [deployReach, setDeployReach] = createSignal<DeployReach | null>(null);
  return {
    arriving,
    setDeploying,
    /** A Unit the board draws: on it, or arriving. */
    here: (id: number) => onBoard(id) || arriving()?.id === id,
    read: {
      /** The Unit as the board draws it: the stand-in while it arrives, else the view's. */
      unitOf: (id: number): Unit | undefined => {
        const standIn = arriving();
        return standIn?.id === id ? standIn : byId(options.view().units, id);
      },
      arriving,
      setArriving: (unit: Unit | null) => void setArriving(unit),
      deploying,
      /** Where the Leading Model of the Unit arriving may end: shaded in place of any reach. */
      deployReach,
      setDeployReach: (reach: DeployReach | null) => void setDeployReach(reach),
    },
  };
}

// The Follower being placed, or the ability point being picked. Set, its spots are shaded in
// place of the reach.
function createAim(onBoard: (unit: number) => boolean) {
  const [aim_raw, setFollowerAim] = createSignal<FollowerAim | null>(null);
  const [pointAim, setPointAim] = createSignal<PointAim | null>(null);
  const [pointBase, setPointBase] = createSignal<Base | null>(null);
  return {
    pointAim,
    // `base`: the body that lands at the point, if any; a blast has none.
    pointBase,
    setPointAim: (aim: PointAim | null, base: Base | null = null) => {
      setPointAim(aim);
      setPointBase(base);
    },
    followerAim: createMemo(() => {
      const aim = aim_raw();
      return aim !== null && onBoard(aim.move.unit) ? aim : null;
    }),
    setFollowerAim: (aim: FollowerAim | null) => void setFollowerAim(aim),
  };
}

// The engine runs synchronously in these memos; the component limits drags to one per frame.
function createQueries(options: BoardOptions, picks: ReturnType<typeof createPicks>) {
  const shading = createMemo((): Answer<Shading> => {
    const aim = picks.followerAim();
    if (aim !== null) return followerShadingOf(options.engine(), options.view(), aim);
    const point = picks.pointAim();
    if (point !== null) return pointShadingOf(options.engine(), options.view(), point);
    const deploy = picks.deployReach();
    if (deploy !== null) return deployShadingOf(options.engine(), options.view(), deploy);
    return shadingOf(options.engine(), options.view(), picks.reach());
  });
  // What is drawn: where a body lands, the spots grown by its Base; `shading` stays raw to snap to.
  const shown = createMemo((): Answer<Shading> => {
    const aim = picks.followerAim();
    if (aim !== null) {
      const model = picks.unitOf(aim.move.unit)?.models[aim.model];
      return shownShading(shading(), model?.base ?? null, model?.facing ?? 0);
    }
    const found = shading();
    const deploy = picks.deployReach();
    if (deploy !== null && picks.pointAim() === null) {
      const leader = picks.unitOf(deploy.unit)?.models[deploy.leader];
      return shownShading(found, leader?.base ?? null, deploy.facing ?? 0);
    }
    if (picks.pointAim() === null) return found;
    const base = picks.pointBase() ?? (found.kind === "ok" ? found.value.base : null);
    return shownShading(found, base, 0);
  });
  const preview = createMemo(
    (): Answer<MovePreview> =>
      previewOf(options.engine(), options.view(), picks.draft(), picks.placed(), picks.deploying()),
  );
  const sight = createMemo((): Answer<Sight> => {
    const observer = tools().line_of_sight ? picks.observer() : null;
    return sightOf(options.engine(), options.view(), observer);
  });
  return { shading, shown, preview, sight };
}

function createCamera(options: BoardOptions) {
  const [camera, setCamera] = createSignal<Viewport>({ scale: 0.1, offset_x: 0, offset_y: 0 });
  // A plain value: a fit runs in the same tick as the resize that changes it.
  let size = { width: 0, height: 0 };
  // Beside it, for what is drawn over the board and must follow its size.
  const [shown_size, setShownSize] = createSignal(size);
  // Until the player pans or zooms, the battlefield stays fitted as the board resizes.
  let fitted = true;
  const fitCamera = (map: { width: number; height: number } = options.view().map) => {
    fitted = true;
    if (size.width === 0 || size.height === 0) return;
    const { width, height } = map;
    setCamera(fitViewport(width, height, size.width, size.height, fit_margin_px));
  };
  const resize = (width: number, height: number) => {
    size = { width, height };
    setShownSize(size);
    if (fitted) fitCamera();
  };
  const moveCamera = (move: (camera: Viewport) => Viewport) => {
    fitted = false;
    setCamera(move);
  };
  const map_size = createMemo(
    () => ({ width: options.view().map.width, height: options.view().map.height }),
    { equals: (a, b) => a.width === b.width && a.height === b.height },
  );
  createEffect(() => map_size(), fitCamera, { defer: true });
  return { camera, setCamera: moveCamera, fit: () => fitCamera(), resize, size: shown_size };
}

/** The drafted Unit as its ghosts stand: the Leading Model at its end, the placed Followers. */
export function ghostUnit(
  preview: Answer<MovePreview>,
  picks: {
    draft: () => Move | null;
    placed: () => HandPlaced[];
    unitOf: (id: number) => Unit | undefined;
    arriving: () => Unit | null;
  },
): Unit[] {
  const [draft, placed] = [picks.draft(), picks.placed()];
  const unit = draft === null ? undefined : picks.unitOf(draft.unit);
  if (draft === null || unit === undefined) return [];
  // A SUMMON's ghost is the new Unit's: the acting Unit stays where it is.
  const base = preview.kind === "ok" ? preview.value.summoned : undefined;
  const leader = unit.models[draft.leader];
  if (base !== undefined && leader !== undefined) {
    return [{ ...unit, models: [{ ...leader, base, position: draft.to }] }];
  }
  // An arriving Unit stands nowhere: a Model not put down is where the engine would set it.
  const set =
    picks.arriving()?.id === unit.id && preview.kind === "ok" ? preview.value.followers : [];
  const models = unit.models.map((model, index) => {
    const put = placed.find((p) => p.model === index)?.at;
    const at = index === draft.leader ? draft.to : (put ?? set.find((s) => s.model === index)?.at);
    return at == null ? model : { ...model, position: at };
  });
  return [{ ...unit, models }];
}

function createInput(
  options: BoardOptions,
  camera: ReturnType<typeof createCamera>,
  ghosts: () => Unit[],
) {
  // Plain state: events of one tick must see each other's result.
  let state = idle;
  const [ruler_ends, setRulerEnds] = createSignal<RulerEnds | null>(null);
  const [dragging, setDragging] = createSignal<number | null>(null);
  const [panning, setPanning] = createSignal(false);
  const context: GestureContext = {
    get ruler_on() {
      return tools().ruler;
    },
    hit: (world, slop_px) => {
      const slop = slop_px / camera.camera().scale;
      return modelAt(ghosts(), world, slop) ?? modelAt(options.view().units, world, slop);
    },
    draggable: (id) => {
      const unit = byId(options.view().units, id);
      return unit !== undefined && (options.draggable?.(unit) ?? false);
    },
    world: (screen) => toWorld(camera.camera(), screen.x, screen.y),
    clamp: (world) => {
      const { width, height } = options.view().map;
      return { x: clampTo(world.x, width), y: clampTo(world.y, height) };
    },
  };
  const act = (effect: Effect) => {
    switch (effect.kind) {
      case "tap":
        options.onTap?.(effect.unit, effect.world);
        return;
      case "pan":
        camera.setCamera((view) => pan(view, effect.dx, effect.dy));
        return;
      case "pinch":
        camera.setCamera((view) => {
          const moved = pan(view, effect.dx, effect.dy);
          return zoomAt(moved, effect.at.x, effect.at.y, effect.factor);
        });
        return;
      case "drag":
        setDragging(effect.drag.phase === "move" ? effect.drag.unit : null);
        options.onLeadingModelDrag?.(effect.drag);
        return;
    }
  };
  const gesture = (event: GestureEvent) => {
    const step = gestureStep(state, event, context);
    state = step.state;
    setPanning(state.mode.kind === "pan");
    setRulerEnds(state.ruler);
    if (step.effect !== null) act(step.effect);
  };
  // The ruler stays until the next press or until the tool goes off.
  createEffect(
    () => tools().ruler,
    (on) => {
      if (!on) gesture({ kind: "clear_ruler" });
    },
  );
  /** What a pointer at `screen` is over, for the cursor. */
  const hover = (screen: ScreenPoint): "draggable" | "model" | null => {
    const hit = unitAt(screen);
    if (hit === null) return null;
    return context.draggable(hit) ? "draggable" : "model";
  };
  const unitAt = (screen: ScreenPoint): number | null =>
    context.hit(context.world(screen), hover_slop_px)?.unit ?? null;
  const terrainUnder = (screen: ScreenPoint) => {
    const view = options.view();
    return terrainAt(view.map.terrain, view.removed_terrain ?? [], context.world(screen));
  };
  return { gesture, ruler_ends, dragging, panning, hover, unitAt, terrainAt: terrainUnder };
}

/** Between two Units the line joins the engine's closest Models and reads its distance. */
function createRuler(options: BoardOptions, ends: () => RulerEnds | null) {
  // The ends move every drag frame; the engine is asked again only when the Units change.
  const pair = createMemo(() => ({ a: ends()?.a_unit ?? null, b: ends()?.b_unit ?? null }), {
    equals: (before, after) => before.a === after.a && before.b === after.b,
  });
  const measured = createMemo((): Answer<Measure> => {
    const on_board = deployedUnits(options.view().units).map((unit) => unit.id);
    const { a, b } = pair();
    if (a === null || b === null || a === b) return { kind: "waiting" };
    if (!on_board.includes(a) || !on_board.includes(b)) return { kind: "waiting" };
    return measureOf(options.engine(), options.view(), a, b);
  });
  const reading = createMemo((): RulerReading | null => {
    const ruler = ends();
    if (ruler === null || !tools().ruler) return null;
    const answer = measured();
    const measure = answer.kind === "ok" ? answer.value : null;
    const centre = (id: number | null, model: number) =>
      byId(options.view().units, id)?.models[model]?.position;
    const a = (measure && centre(ruler.a_unit, measure.model_a)) ?? ruler.a;
    const b = (measure && centre(ruler.b_unit, measure.model_b)) ?? ruler.b;
    return { a, b, length: rulerLength(a, b), measure };
  });
  return { measured, reading };
}

function clampTo(value: number, max: number): number {
  return Math.min(Math.max(Math.round(value), 0), max);
}
