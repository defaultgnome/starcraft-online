// The only file that touches wasm memory. Everything else gets plain values.
import type {
  AbilityOption,
  ActionKind,
  Battlefield,
  BattlefieldCheck,
  BlastCover,
  ClearanceObstacles,
  CommandAttack,
  EngineExports,
  Base,
  Event,
  FollowersCheck,
  GameView,
  LineOfSight,
  LineOfSightInput,
  ListCheck,
  ListTotalsInput,
  Measure,
  DeployCheck,
  Move,
  MoveCheck,
  Point,
  Reach,
  Shading,
  Spot,
  SupplyReport,
  TableLimits,
  TableSettings,
  TargetOption,
  TokenKind,
  Totals,
  Trigger,
  UnitWeapon,
  ValidateListInput,
  WasmResult,
} from "../gen/engine";

export type EngineResult<T> = WasmResult<T>;

/** What the browser asks the rules engine. A `failure` is a message for the player. */
export interface Engine {
  /** One event of the game channel, applied to the view it belongs to. */
  apply(view: GameView, event: Event): EngineResult<GameView>;
  /** The view's State hash: 16 hex digits, compared with the server's. */
  hashView(view: GameView): EngineResult<string>;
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
  /** The enemy Units a Charge may name. */
  chargeTargets(view: GameView, unit: number): EngineResult<number[]>;
  /** Where a Leading Model may end a Move, Run or Disengage. */
  moveReach(view: GameView, reach: Reach): EngineResult<Shading>;
  /** Whether a move is legal, and its path. */
  checkMove(view: GameView, move: Move): EngineResult<MoveCheck>;
  /** Where a Unit in Reserves starts a Deploy to a spot, and whether the spot is in reach. */
  checkDeploy(view: GameView, unit: number, to: Point): EngineResult<DeployCheck>;
  /** Where the other Models go after the Leading Model (auto-coherency). */
  placeFollowers(view: GameView, move: Move): EngineResult<Spot[]>;
  /** Whether Followers placed by hand (one point each, in Model order) are legal (R-081). */
  checkFollowers(
    view: GameView,
    move: Move,
    followers: Point[],
    follower_facings?: number[],
  ): EngineResult<FollowersCheck>;
  /** What a token of the kind is set as (a Force Wall is an oval); null with no size yet. */
  tokenBase(kind: TokenKind): EngineResult<Base | null>;
  /** `seen[i]`: the Models of `b` that Model i of `a` sees. */
  visibleModels(view: GameView, a: number, b: number): EngineResult<number[][]>;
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

/** Pure over its exports, so tests pass fakes. */
export function engineFrom(exports: EngineExports): Engine {
  return {
    apply: (view, event) => call(exports, exports.apply, { view, event }),
    hashView: (view) => call(exports, exports.hashView, { view }),
    listTotals: (input) => call(exports, exports.listTotals, input),
    validateList: (input) => call(exports, exports.validateList, input),
    tableLimits: (settings) => call(exports, exports.tableLimits, settings),
    supply: (view) => call(exports, exports.supply, { view }),
    checkBattlefield: (map) => call(exports, exports.checkBattlefield, { map: battlefieldOf(map) }),
    lineOfSight: (input) =>
      call(exports, exports.lineOfSight, { ...input, map: battlefieldOf(input.map) }),
    clearanceObstacles: (map) =>
      call(exports, exports.clearanceObstacles, { map: battlefieldOf(map) }),
    legalActions: (view, unit) => call(exports, exports.legalActions, { view, unit }),
    usableAbilities: (view, unit) => call(exports, exports.usableAbilities, { view, unit }),
    eligibleReactions: (view, player, trigger) =>
      call(exports, exports.eligibleReactions, { view, player, trigger }),
    unitWeapons: (view, unit) => call(exports, exports.unitWeapons, { view, unit }),
    validTargets: (view, unit, weapon) =>
      call(exports, exports.validTargets, { view, unit, weapon }),
    blastCover: (view, centre, attack) =>
      call(exports, exports.blastCover, { view, centre, attack }),
    chargeTargets: (view, unit) => call(exports, exports.chargeTargets, { view, unit }),
    moveReach: (view, reach) => call(exports, exports.moveReach, { view, reach }),
    checkMove: (view, move) => call(exports, exports.checkMove, { view, move }),
    checkDeploy: (view, unit, to) => call(exports, exports.checkDeploy, { view, unit, to }),
    placeFollowers: (view, move) => call(exports, exports.placeFollowers, { view, move }),
    checkFollowers: (view, move, followers, follower_facings = []) =>
      call(exports, exports.checkFollowers, { view, move, followers, follower_facings }),
    tokenBase: (kind) => call(exports, exports.tokenBase, { kind }),
    visibleModels: (view, a, b) => call(exports, exports.visibleModels, { view, a, b }),
    measure: (view, a, b) => call(exports, exports.measure, { view, a, b }),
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

/** Compiles `engine.wasm` (it has no imports). For tests; the browser streams it. */
export async function instantiateEngine(bytes: BufferSource): Promise<Engine> {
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

type Export = (ptr: number, len: number) => number;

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

// Exactly one of `ok` or `failure`, and a failure is a message.
function resultOf<O>(raw: unknown): EngineResult<O> {
  if (typeof raw === "object" && raw !== null) {
    const has_ok = "ok" in raw;
    if (has_ok !== "failure" in raw) {
      if (has_ok) return raw as { ok: O };
      if ("failure" in raw && typeof raw.failure === "string") return { failure: raw.failure };
    }
  }
  throw new EngineError("The engine result is bad.");
}
