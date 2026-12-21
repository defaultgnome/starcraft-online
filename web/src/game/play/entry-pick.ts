// The Deploy being picked: the Entry Edges it may come over and the spot it goes to. The Leading
// Model and then the other Models are set as a Move's are, on the same stage; the Unit in
// Reserves is held by the board as a stand-in while it arrives.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  DeployCheck,
  DeployReach,
  DeployVia,
  DeployWay,
  GameView,
  Point,
  Zone,
} from "../../gen/engine";
import type { BoardModel, DeployPick, LeadingModelDrag } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { rejectionMessage } from "../room-status";
import { deployMenu } from "./deploy-menu";
import { createHeld, type Menu } from "./menu";
import { type PathPick, type PathStage, createPathStage } from "./path-stage";
import { handRefusal } from "./action-words";
import { createPathChanges, newPick } from "./path-gestures";
import { type Preview, withFollowers } from "./path-answer";
import { autoCoherency, dragFollower, nearestOpen, tapPlace } from "./path-place";
import { onMap } from "./path-shape";
import { baseOfProfile, standIn } from "./reserve-base";
import type { Staged } from "./staged";
import { turned } from "./turn";

const own_edge: DeployVia = { entry_edge: {} };

export interface EntryPickOptions {
  view: () => GameView;
  seat: () => number | null;
  content: () => ContentData;
  engine: () => Engine | null;
  board: BoardModel;
  stage: (staged: Staged | null) => void;
}

type StagedDeploy = Extract<Staged, { kind: "deploy" }>;

/** What the engine says of a Deploy to a spot, or why it could not. */
type Checked = { kind: "ok"; check: DeployCheck } | { kind: "failed"; message: string };

/** The Entry Edges of a Deploy and the ground its Leading Model may be set on. */
export function deployArea(check: DeployCheck): DeployPick {
  const { edges, starts, reach, range, placed, radius } = check;
  const zones = check.zones.map((zone) => grown(zone, radius));
  // A Model set down is drawn its PLACE's range; one moved in, its Speed.
  const distance = placed ? range : reach;
  const lines =
    distance > 0 && starts.length > 0 ? { lines: starts, distance, inset: radius } : null;
  return { edges, reach: lines, zones };
}

export function createEntryPick(options: EntryPickOptions) {
  const stage = createPathStage(options);
  // A plain value: a tap in the tick the Deploy was chosen must see it.
  let picked: number | null = null;
  const ways = createWays(options);
  const { baseOf, checkOf } = deployLookups(options);
  const leading = createLeading(options, stage, ways, checkOf);
  const { committed, aimLeader, turn } = leading;

  const clear = () => {
    stage.drop();
    options.board.setArriving(null);
    options.board.setDeployReach(null);
    options.board.setDeployPick(null);
  };
  /** The way chosen puts the Unit on the stage; with none chosen, there is nothing to aim. */
  const open = () => {
    clear();
    options.stage(null);
    const via = ways.chosen();
    const reserve = picked === null ? undefined : options.board.unitOf(picked);
    const base = picked === null ? null : baseOf(picked);
    if (via === null || reserve === undefined || base === null) return;
    options.board.setArriving(standIn(reserve, base));
    const start = { unit: reserve.id, kind: "move", leader: 0, stuck: null } as const;
    const pick = newPick({ ...start, distance: null, targets: [] });
    stage.begin({ ...pick, chosen: true, deploy: { via, from: null } });
    leading.shade();
  };
  return {
    preview: (staged: StagedDeploy): Preview => {
      const { unit, to, via, facing } = staged;
      return deployPreview(checkOf(unit, to, via ?? own_edge, facing), options.board, staged);
    },
    menu: (): Menu | null =>
      ways.menu((via) => {
        ways.choose(via);
        open();
      }),
    start(unit: number) {
      picked = unit;
      ways.list(unit);
      open();
    },
    drop() {
      picked = null;
      ways.drop();
      clear();
    },
    owns: (unit: number) => stage.current()?.unit === unit,
    committed,
    /** A tap says where the Leading Model goes, then places or selects the others. */
    tapEnd(world: Point): boolean {
      if (picked === null) return false;
      // With a way yet to be chosen a tap takes no spot, but it is not a tap on empty board.
      if (stage.current() === null) return true;
      if (committed()) return tapPlace(stage, world);
      aimLeader(onMap(options.view(), world));
      return true;
    },
    draggable: (unit: { id: number }) => committed() && stage.current()?.unit === unit.id,
    /** Only the other Models are dragged; the Leading Model is re-aimed by a tap, or X. */
    // ponytail: re-aim by tapping while one Model; with more, X starts over.
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      const pick = stage.current();
      const set = pick !== null && pick.unit === unit && committed();
      if (set && leading_model !== pick.leader) dragFollower(stage, phase, leading_model, to);
    },
    turnable: stage.turnable,
    turn,
    autoCoherency: () => autoCoherency(stage),
    withFollowers: (staged: StagedDeploy) => withFollowers(options, stage.current(), staged),
  };
}

/** The Leading Model's end: its shading and the nearest spot a tap snaps to. */
function createLeading(
  options: EntryPickOptions,
  stage: PathStage,
  ways: ReturnType<typeof createWays>,
  checkOf: ReturnType<typeof deployLookups>["checkOf"],
) {
  /** The Leading Model is down on a legal spot and there are Models to set after it. */
  const committed = () => {
    const pick = stage.current();
    const models =
      pick === undefined || pick === null
        ? 0
        : (options.board.unitOf(pick.unit)?.models.length ?? 0);
    return pick?.committed === true && models > 1;
  };
  const reachOf = (pick: PathPick, via: DeployVia): DeployReach => ({
    unit: pick.unit,
    via,
    leader: pick.leader,
    facing: pick.facing,
  });
  /** The edges of the way chosen, and where the Leading Model may go: the engine shades it. */
  const shade = () => {
    const pick = stage.current();
    const via = ways.chosen();
    const found = pick === null || via === null ? null : checkOf(pick.unit, { x: 0, y: 0 }, via);
    const edges = found?.kind === "ok" ? found.check.edges : [];
    options.board.setDeployPick(pick === null ? null : { edges, reach: null, zones: [] });
    const asking = pick !== null && via !== null && !committed();
    options.board.setDeployReach(asking ? reachOf(pick, via) : null);
  };
  /** The Leading Model goes to the nearest spot it may end on, from where the engine starts it. */
  const aimLeader = (asked: Point) => {
    const pick = stage.current();
    const via = ways.chosen();
    if (pick === null || via === null) return;
    const cells = options.engine()?.deployReach(options.view(), reachOf(pick, via));
    const spot = (cells && "ok" in cells ? nearestOpen(cells.ok, asked) : null) ?? asked;
    const found = checkOf(pick.unit, spot, via, pick.facing ?? 0);
    const to = found.kind === "ok" ? found.check.to : spot;
    const from = found.kind === "ok" && !found.check.placed ? found.check.from : null;
    pick.deploy = { via: found.kind === "ok" ? found.check.via : via, from };
    stage.stageEnd(to, { commit: true });
    shade();
  };
  const changes = createPathChanges(stage);
  const turn = (step: number): boolean => {
    const pick = stage.current();
    if (pick === null || !stage.turnable()) return false;
    if (pick.focus !== null) return changes.turn(step);
    pick.facing = turned(stage.endFacing(), step);
    if (pick.end === null) shade();
    else aimLeader(pick.end);
    return true;
  };
  return { committed, shade, aimLeader, turn };
}

/** The ways the Unit picked may Deploy, and the one chosen: the only one, or the player's. */
function createWays(options: EntryPickOptions) {
  const held = createHeld<{ ways: DeployWay[]; chosen: DeployVia | null }>();
  return {
    chosen: () => held.now()?.chosen ?? null,
    list(unit: number) {
      const found = options.engine()?.deployWays(options.view(), unit);
      const ways = found !== undefined && "ok" in found ? found.ok : [];
      // With none listed, the Entry Edge's preview says why not.
      const only = ways.length > 1 ? null : (ways[0]?.via ?? own_edge);
      held.set({ ways, chosen: only });
    },
    choose(via: DeployVia) {
      const now = held.now();
      if (now !== null) held.set({ ...now, chosen: via });
    },
    drop: () => held.set(null),
    menu(choose: (via: DeployVia) => void): Menu | null {
      const now = held.read();
      const seat = options.seat();
      if (now === null || seat === null || now.ways.length < 2) return null;
      const input = { content: options.content(), view: options.view(), seat };
      return deployMenu({ ...input, ...now, choose });
    },
  };
}

/** What the engine and the content say of a Deploy: the Base it is set as, and the check. */
function deployLookups(options: EntryPickOptions) {
  const baseOf = (unit: number) => {
    const id = options.view().units.find((other) => other.id === unit)?.profile;
    const profile = options.content().units.find((other) => other.id === id);
    return profile === undefined ? null : baseOfProfile(profile);
  };
  const checkOf = (unit: number, to: Point, via: DeployVia, facing = 0): Checked => {
    const engine = options.engine();
    if (engine === null) return { kind: "failed", message: "The rules are not loaded yet." };
    const answer = engine.checkDeploy(options.view(), unit, to, via, facing);
    return "failure" in answer
      ? { kind: "failed", message: answer.failure }
      : { kind: "ok", check: answer.ok };
  };
  return { baseOf, checkOf };
}

/**
 * What the engine measured for the Deploy: the best start and the length from it, or for a Unit
 * set down, its range, and whether it ends in an enemy Zone of Influence. Walls are left to
 * Confirm. A Deploy never removes Models for Coherency: the engine refuses it instead (rules
 * 8.5.5), so it has no warning.
 */
function deployPreview(checked: Checked, board: BoardModel, staged: StagedDeploy): Preview {
  const reached = reachedPreview(checked);
  return reached.ready ? placedPreview(reached, board, staged) : reached;
}

function reachedPreview(checked: Checked): Preview {
  if (checked.kind === "failed") return { lines: [checked.message], ready: false, lost: [] };
  const preview = reachPreview(checked.check);
  if (!checked.check.in_zone) return preview;
  const lines = [...preview.lines, rejectionMessage({ engine: "in_zone_of_influence" })];
  return { ...preview, lines, ready: false };
}

/** The other Models as the engine judges them at the spot: a Deploy is refused, not thinned. */
function placedPreview(preview: Preview, board: BoardModel, { unit, to }: StagedDeploy): Preview {
  const answer = board.preview();
  // Not ready until the engine has judged the other Models too.
  const unjudged: Preview = { ...preview, ready: false };
  if (answer.kind === "failed") return { ...unjudged, lines: [...preview.lines, answer.message] };
  if (answer.kind !== "ok") return unjudged;
  const { move, hand_problem, lost } = answer.value;
  // An answer about an earlier drag frame says nothing of this one.
  if (move.unit !== unit || move.to.x !== to.x || move.to.y !== to.y) return unjudged;
  if (hand_problem !== null) {
    return {
      lines: [...preview.lines, handRefusal(hand_problem)],
      ready: false,
      lost: [],
      bad: true,
    };
  }
  if (lost.length === 0) return preview;
  const lines = [...preview.lines, "Place every Model In Coherency."];
  return { lines, ready: false, lost: [], bad: true };
}

/** `zone` grown by a Base's `radius`: where that Base's centre would put it in the zone. */
// ponytail: square corners and the Base's longest reach; an oval side-on may stand a bit closer.
function grown({ box: { min, max } }: Zone, radius: number): Zone {
  return {
    box: {
      min: { x: min.x - radius, y: min.y - radius },
      max: { x: max.x + radius, y: max.y + radius },
    },
  };
}

function reachPreview(check: DeployCheck): Preview {
  const { from, length, reach, within, placed } = check;
  if (placed) {
    const far =
      reach > 0 ? `Not within ${inchLabel(reach)} of where it may be set.` : "It cannot go there.";
    return { lines: [within ? "Deploy here" : far], ready: within, lost: [] };
  }
  if (reach === 0) return { lines: ["It cannot move."], ready: false, lost: [] };
  if (from === null) {
    return { lines: ["You have no Entry Edge to Deploy from."], ready: false, lost: [] };
  }
  const lines = [`Deploy ${inchLabel(length)}`];
  if (!within) lines.push(`More than its Speed of ${inchLabel(reach)}.`);
  return { lines, ready: within, lost: [] };
}
