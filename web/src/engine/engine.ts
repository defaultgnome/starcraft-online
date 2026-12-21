// The only file that touches wasm memory. Everything else gets plain values.
import type {
  AbilityOption,
  ActionKind,
  Battlefield,
  BattlefieldCheck,
  BlastCover,
  CasualtyChoices,
  ClearanceObstacles,
  CommandAttack,
  EngineExports,
  Base,
  Event,
  FollowersCheck,
  FreeEdge,
  GameView,
  LineOfSight,
  LineOfSightInput,
  ListCheck,
  ListTotalsInput,
  Measure,
  DeployCheck,
  DeployReach,
  Deploying,
  Discount,
  DeployVia,
  DeployWay,
  Move,
  MoveCheck,
  Point,
  PointAim,
  Reach,
  Shading,
  Spot,
  SupplyReport,
  TableLimits,
  TableSettings,
  TargetOption,
  ChargeOption,
  TokenKind,
  Totals,
  Trigger,
  UnitWeapon,
  ValidateListInput,
} from "../gen/engine";

/** What the wasm sends, with a full board's `board_full` as a failure and its code. */
export type EngineResult<T> = { ok: T } | { failure: string; code?: "board_full" };

/** `previewMove`'s answer (engine/src/query/preview.zig `MovePreview`). */
export interface MovePreviewCheck {
  check: MoveCheck;
  /** Where the Unit's other Models go; empty unless `check.problem` is null. */
  spots: Spot[];
  /** The hand placement check: null unless `placed` covers every Model with no spot. */
  followers_check: FollowersCheck | null;
  /** The most the move may go, 1/100 inch; null for an ability's path or a Unit with no Speed. */
  reach: number | null;
  /** The legal end used in place of an illegal `move.to`; the rest is of the move there. */
  snapped: Point | null;
}

/** `autoCoherency`'s answer (engine/src/query/preview.zig `AutoCoherency`). */
export interface AutoCoherency {
  spots: Spot[];
  /** Every Follower has a spot In Coherency. */
  in_coherency: boolean;
}

/** A Model the player put down by hand (R-001). */
export interface HandPlaced {
  model: number;
  at: Point;
  /** The way it ends facing (R-192); absent: the Leading Model's end facing. */
  facing?: number;
}

/** What one Unit sees of another (engine/src/query/sight.zig `Sight`). */
export interface UnitSight {
  unit: number;
  /** `seen[i]`: the Models of `unit` that Model i of the observer sees. */
  seen: number[][];
}

/** What the browser asks the rules engine. A `failure` is a message for the player. */
export interface Engine {
  /**
   * One message of the game channel: its events applied in order to the view they belong to,
   * and the State hash of the view after them (16 hex digits, compared with the server's).
   */
  applyEvents(view: GameView, events: Event[]): EngineResult<{ view: GameView; hash: string }>;
  /** What a pick costs; no Faction Card is needed. */
  listTotals(input: ListTotalsInput): EngineResult<Totals>;
  /** The legality of a list, with the engine's own words for each violation. */
  validateList(input: ValidateListInput): EngineResult<ListCheck>;
  /** The Mineral and Vespene Gas limits of a table. */
  tableLimits(settings: TableSettings): EngineResult<TableLimits>;
  /** The Supply Pool, each player's Supply and each Unit's Current Supply Value. */
  supply(view: GameView): EngineResult<SupplyReport>;
  /** The map builder's load check of a battlefield. */
  checkBattlefield(map: Battlefield): EngineResult<BattlefieldCheck>;
  /** Line of sight between two bases on a battlefield with no Units. */
  lineOfSight(input: LineOfSightInput): EngineResult<LineOfSight>;
  /** The obstacles of Gap Clearance on a battlefield, as closure segments. */
  clearanceObstacles(map: Battlefield): EngineResult<ClearanceObstacles>;
  /** What the Unit may do under the decision on top. */
  legalActions(view: GameView, unit: number): EngineResult<ActionKind[]>;
  /** The Active Abilities the Unit's player could use with it now. */
  usableAbilities(view: GameView, unit: number): EngineResult<AbilityOption[]>;
  /** The Reactions a player may answer a trigger with. */
  eligibleReactions(
    view: GameView,
    player: number,
    trigger: Trigger,
  ): EngineResult<AbilityOption[]>;
  /** The Units a trigger names, each once: its Unit, targets, attacker, enabler. */
  triggerNamed(trigger: Trigger): EngineResult<number[]>;
  /** The Unit's weapons by slot index: what an attack's `weapon` names. */
  unitWeapons(view: GameView, unit: number): EngineResult<UnitWeapon[]>;
  /** What the Unit's ranged weapon may be aimed at, with the dice it would roll. */
  validTargets(view: GameView, unit: number, weapon: number): EngineResult<TargetOption[]>;
  /** The Models a Blast Template covers: a weapon's attack, or an ability's `centre`. */
  blastCover(
    view: GameView,
    centre: Point | null,
    attack: CommandAttack | null,
  ): EngineResult<BlastCover>;
  /** The enemy Units a Charge may name, and the roll each takes on top of `targets`. */
  chargeOptions(view: GameView, unit: number, targets: number[]): EngineResult<ChargeOption[]>;
  /** Where a Leading Model may end a Move, Run or Disengage. */
  moveReach(view: GameView, reach: Reach): EngineResult<Shading>;
  /**
   * Where the Leading Model of a Unit in Reserves may end its Deploy by `reach.via`: '#' where
   * Confirm accepts it. Send the spot to `checkDeploy` for the command's `from` and `to`.
   */
  deployReach(view: GameView, reach: DeployReach): EngineResult<Shading>;
  /** Whether a move of the Leading Model is legal, as its Action judges it, and its path. */
  checkMove(view: GameView, move: Move): EngineResult<MoveCheck>;
  /**
   * Whether a move is legal and its path; for a legal one, where the other Models go
   * (auto-coherency); and once `placed` is not empty and covers every Model with no place,
   * whether that hand placement is legal (R-081). With `deploy`, `move.unit` is in Reserves
   * and `move` is its Deploy: judged as Confirm judges one, with no snap.
   */
  previewMove(
    view: GameView,
    move: Move,
    placed: HandPlaced[],
    deploy?: Deploying,
  ): EngineResult<MovePreviewCheck>;
  /**
   * Where the Follower `model` may be set In Coherency range after a legal move, clear of the
   * other Models of `placed`. Coherency Links are not judged. `deploy` as for `previewMove`.
   */
  followerReach(
    view: GameView,
    move: Move,
    placed: HandPlaced[],
    model: number,
    deploy?: Deploying,
  ): EngineResult<Shading>;
  /**
   * Every Follower In Coherency after a legal move: each Model of `placed` (all of them, where
   * they are now) that may stay does, and the others are set around those. With `deploy`, a
   * Deploy with no room for them gives `in_coherency` false and no spots: place them by hand.
   */
  autoCoherency(
    view: GameView,
    move: Move,
    placed: HandPlaced[],
    deploy?: Deploying,
  ): EngineResult<AutoCoherency>;
  /**
   * Where a Unit in Reserves starts a Deploy to a spot by a way, and whether the spot is in
   * reach. `facing` turns the Leading Model at a Faction Indicator.
   */
  checkDeploy(
    view: GameView,
    unit: number,
    to: Point,
    via: DeployVia,
    facing?: number | null,
  ): EngineResult<DeployCheck>;
  /**
   * Where an ability aimed at a point may be aimed next: '#' over the whole battlefield where it
   * accepts `aim.targets` and that point.
   */
  pointTargets(view: GameView, aim: PointAim): EngineResult<Shading>;
  /** The Units an ability may target next, after `aim.targets`. */
  abilityTargets(view: GameView, aim: PointAim): EngineResult<number[]>;
  /** What the cards must still pay for it; null when the player chooses, or it is refused. */
  abilityDue(view: GameView, aim: PointAim, discounts: Discount[]): EngineResult<number | null>;
  /** The stretches of table edge that are no Entry Edge and not denied to `player`. */
  freeEdges(view: GameView, player: number): EngineResult<FreeEdge[]>;
  /** Under a casualties Decision: `picked` with what it forces, and what may be picked next. */
  casualtyChoices(view: GameView, picked: number[]): EngineResult<CasualtyChoices>;
  /** Every way a Unit in Reserves may Deploy now, its own Entry Edge first. */
  deployWays(view: GameView, unit: number): EngineResult<DeployWay[]>;
  /** What a token of the kind is set as (a Force Wall is an oval); null with no size yet. */
  tokenBase(kind: TokenKind): EngineResult<Base | null>;
  /** What `observer` sees of every other Unit on the battlefield, in view order. */
  visibleModelsAll(view: GameView, observer: number): EngineResult<UnitSight[]>;
  /** Closest Bases' edge distance between two Units, and whether they are Engaged. */
  measure(view: GameView, a: number, b: number): EngineResult<Measure>;
}

/** The engine misbehaved: out of memory or a result with no shape. A bug, not a message. */
export class EngineError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "EngineError";
  }
}

const encoder = new TextEncoder();
const decoder = new TextDecoder();
const result_header_len = 4;

/**
 * Soft limit, views: how many the engine holds for this page at once (engine
 * `ViewStore.views_max`). The least recently asked about is dropped, and sent again if asked
 * about later.
 */
export const views_held_max = 8;

type ViewQuery = {
  [K in keyof EngineExports]: EngineExports[K] extends Export ? K : never;
}[keyof EngineExports];

/** Pure over its exports, so tests pass fakes. */
export function engineFrom(exports: EngineExports): Engine {
  const ask = viewAsker(exports);
  return {
    applyEvents: (view, events) => ask("applyEvents", view, { events }),
    listTotals: (input) => call(exports, exports.listTotals, input),
    validateList: (input) => call(exports, exports.validateList, input),
    tableLimits: (settings) => call(exports, exports.tableLimits, settings),
    supply: (view) => ask("supply", view, {}),
    checkBattlefield: (map) => call(exports, exports.checkBattlefield, { map: battlefieldOf(map) }),
    lineOfSight: (input) =>
      call(exports, exports.lineOfSight, { ...input, map: battlefieldOf(input.map) }),
    clearanceObstacles: (map) =>
      call(exports, exports.clearanceObstacles, { map: battlefieldOf(map) }),
    legalActions: (view, unit) => ask("legalActions", view, { unit }),
    usableAbilities: (view, unit) => ask("usableAbilities", view, { unit }),
    eligibleReactions: (view, player, trigger) =>
      ask("eligibleReactions", view, { player, trigger }),
    triggerNamed: (trigger) => call(exports, exports.triggerNamed, trigger),
    unitWeapons: (view, unit) => ask("unitWeapons", view, { unit }),
    validTargets: (view, unit, weapon) => ask("validTargets", view, { unit, weapon }),
    blastCover: (view, centre, attack) => ask("blastCover", view, { centre, attack }),
    chargeOptions: (view, unit, targets) => ask("chargeOptions", view, { unit, targets }),
    moveReach: (view, reach) => ask("moveReach", view, { reach }),
    checkMove: (view, move) => ask("checkMove", view, { move }),
    deployReach: (view, reach) => ask("deployReach", view, { reach }),
    previewMove: (view, move, placed, deploy) =>
      ask("previewMove", view, { move, placed, deploy: deploy ?? null }),
    followerReach: (view, move, placed, model, deploy) =>
      ask("followerReach", view, { move, placed, model, deploy: deploy ?? null }),
    autoCoherency: (view, move, placed, deploy) =>
      ask("autoCoherency", view, { move, placed, deploy: deploy ?? null }),
    checkDeploy: (view, unit, to, via, facing = null) =>
      ask("checkDeploy", view, { unit, to, via, facing }),
    pointTargets: (view, aim) => ask("pointTargets", view, { aim }),
    abilityTargets: (view, aim) => ask("abilityTargets", view, { aim }),
    abilityDue: (view, aim, discounts) => ask("abilityDue", view, { aim, discounts }),
    freeEdges: (view, player) => ask("freeEdges", view, { player }),
    casualtyChoices: (view, picked) => ask("casualtyChoices", view, { picked }),
    deployWays: (view, unit) => ask("deployWays", view, { unit }),
    tokenBase: (kind) => call(exports, exports.tokenBase, { kind }),
    visibleModelsAll: (view, unit) => ask("visibleModelsAll", view, { unit }),
    measure: (view, a, b) => ask("measure", view, { a, b }),
  };
}

/**
 * Asks a query about a view the engine holds, sending the view only the first time. Views are
 * never changed in place (a new event makes a new view), so one held view answers for its
 * object until it is dropped.
 */
function viewAsker(exports: EngineExports) {
  // Insertion order is recency: the first entry is the least recently asked about.
  const held = new Map<GameView, number>();
  const handleOf = (view: GameView): EngineResult<number> => {
    const handle = held.get(view);
    if (handle !== undefined) {
      held.delete(view);
      held.set(view, handle);
      return { ok: handle };
    }
    const oldest = held.entries().next();
    if (held.size >= views_held_max && !oldest.done) {
      held.delete(oldest.value[0]);
      exports.dropView(oldest.value[1]);
    }
    const result = call<GameView, number>(exports, exports.setView, view);
    if ("ok" in result) held.set(view, result.ok);
    return result;
  };
  return <O>(name: ViewQuery, view: GameView, input: object): EngineResult<O> => {
    const handle = handleOf(view);
    if ("failure" in handle) return handle;
    return call(exports, exports[name], { view: handle.ok, ...input });
  };
}

/** Only the fields the engine reads: it refuses unknown ones such as a map file's `art`. */
export function battlefieldOf(map: Battlefield): Battlefield {
  return {
    width: map.width,
    height: map.height,
    terrain: map.terrain.map((piece) => ({
      footprint: piece.footprint,
      size: piece.size,
      kind: piece.kind,
      on: piece.on,
      access_points: piece.access_points,
      group: piece.group,
    })),
  };
}

type Export = (ptr: number, len: number) => number;

/** Compiles `engine.wasm` (it has no imports) from bytes, when it was not served as wasm. */
async function instantiateEngine(bytes: BufferSource): Promise<Engine> {
  const { instance } = await WebAssembly.instantiate(bytes, {});
  return engineFrom(instance.exports as unknown as EngineExports);
}

/** Streams `response` when the server says it is wasm, otherwise reads it whole. */
export async function instantiateEngineResponse(response: Response): Promise<Engine> {
  if (response.headers.get("content-type")?.includes("application/wasm")) {
    const { instance } = await WebAssembly.instantiateStreaming(response, {});
    return engineFrom(instance.exports as unknown as EngineExports);
  }
  return instantiateEngine(await response.arrayBuffer());
}

/**
 * One call: JSON in, JSON out, both buffers handed back.
 *
 * Never keep a typed array over `memory.buffer` across a call: a call may grow the memory,
 * which detaches the old buffer. Every view here is made right before it is used.
 */
function call<I, O>(exports: EngineExports, fn: Export, input: I): EngineResult<O> {
  const bytes = encoder.encode(JSON.stringify(input));
  if (bytes.length === 0) throw new EngineError("The engine was given no input.");
  const ptr = exports.alloc(bytes.length);
  if (ptr === 0) throw new EngineError("The engine is out of memory.");
  let out = 0;
  let out_len = 0;
  try {
    new Uint8Array(exports.memory.buffer, ptr, bytes.length).set(bytes);
    out = fn(ptr, bytes.length);
    if (out === 0) throw new EngineError("The engine is out of memory.");
    // The length is read first and kept: the result is freed with it however the checks go.
    out_len = result_header_len;
    const memory_len = exports.memory.buffer.byteLength;
    if (out + result_header_len > memory_len) throw new EngineError("The engine result is bad.");
    const json_len = new DataView(exports.memory.buffer).getUint32(out, true);
    out_len = result_header_len + json_len;
    if (out + out_len > memory_len) throw new EngineError("The engine result is bad.");
    const text = decoder.decode(
      new Uint8Array(exports.memory.buffer, out + result_header_len, json_len),
    );
    return resultOf<O>(JSON.parse(text));
  } finally {
    exports.free(ptr, bytes.length);
    if (out !== 0) exports.free(out, out_len);
  }
}

// Exactly one of `ok`, `failure` or `board_full`, and a failure is a message.
function resultOf<O>(raw: unknown): EngineResult<O> {
  if (typeof raw === "object" && raw !== null) {
    const kinds = ["ok", "failure", "board_full"].filter((key) => key in raw);
    if (kinds.length === 1) {
      const kind = kinds[0] as string;
      if (kind === "ok") return raw as { ok: O };
      const text = (raw as Record<string, unknown>)[kind];
      if (typeof text === "string") {
        return kind === "board_full" ? { failure: text, code: "board_full" } : { failure: text };
      }
    }
  }
  throw new EngineError("The engine result is bad.");
}
