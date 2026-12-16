// The Deploy being picked: the Entry Edges it may come over and the spot it goes to.
import { createSignal } from "solid-js";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { DeployCheck, DeployVia, DeployWay, GameView, Point, Zone } from "../../gen/engine";
import type { BoardModel, DeployPick } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { rejectionMessage } from "../room-status";
import { deployMenu } from "./deploy-menu";
import { createHeld, type Menu } from "./menu";
import type { Preview } from "./path-pick";
import { onMap } from "./path-shape";
import { baseOfProfile } from "./reserve-base";
import type { Staged } from "./staged";
import { turnable, turned } from "./turn";

const own_edge: DeployVia = { entry_edge: {} };

export interface EntryPickOptions {
  view: () => GameView;
  seat: () => number | null;
  content: () => ContentData;
  engine: () => Engine | null;
  board: BoardModel;
  stage: (staged: Staged | null) => void;
}

/** What the engine says of a Deploy to a spot, or why it could not. */
type Checked = { kind: "ok"; check: DeployCheck } | { kind: "failed"; message: string };

/** The Entry Edges of a Deploy and the ground its Leading Model may be set on. */
export function deployArea(check: DeployCheck): Omit<DeployPick, "ghost"> {
  const { edges, starts, reach, range, placed, radius } = check;
  const zones = check.zones.map((zone) => grown(zone, radius));
  // A Model set down is drawn its PLACE's range; one moved in, its Speed.
  const distance = placed ? range : reach;
  const lines =
    distance > 0 && starts.length > 0 ? { lines: starts, distance, inset: radius } : null;
  return { edges, reach: lines, zones };
}

export function createEntryPick(options: EntryPickOptions) {
  // A plain value: a tap in the tick the Deploy was chosen must see it.
  let picked: number | null = null;
  const { opened, bump } = createBump();
  // The way the Leading Model ends facing (R-192), and the spot last aimed.
  let facing = 0;
  let aimed: Point | null = null;
  const ways = createWays(options);
  const { baseOf, checkOf, pickOf } = deployLookups(options);
  const turns = (unit: number) => {
    const base = baseOf(unit);
    return base !== null && turnable(base);
  };

  const aim = (to: Point) => {
    const via = ways.chosen();
    if (picked === null || via === null) return;
    aimed = to;
    const { pick, sent } = pickOf(picked, to, facing, via);
    options.board.setDeployPick(pick);
    options.stage({
      kind: "deploy",
      unit: picked,
      leader: 0,
      from: pick.ghost === null || sent.placed ? null : pick.ghost.from,
      to: sent.to,
      ...(facing === 0 ? {} : { facing }),
      ...("entry_edge" in sent.via ? {} : { via: sent.via }),
    });
  };
  /** The edges and reach of the way chosen, before any spot; nothing while it is asked. */
  const show = () => {
    const via = ways.chosen();
    const shown = picked === null || via === null ? null : pickOf(picked, null, facing, via);
    options.board.setDeployPick(shown?.pick ?? null);
  };
  const choose = (via: DeployVia) => {
    ways.choose(via);
    aimed = null;
    options.stage(null);
    show();
  };

  return {
    preview: ({ unit, to, via, facing }: Extract<Staged, { kind: "deploy" }>): Preview =>
      deployPreview(checkOf(unit, to, via ?? own_edge, facing)),
    menu: (): Menu | null => ways.menu(choose),
    start(unit: number) {
      picked = unit;
      bump();
      facing = 0;
      aimed = null;
      ways.list(unit);
      show();
    },
    drop() {
      picked = null;
      bump();
      aimed = null;
      ways.drop();
      options.board.setDeployPick(null);
    },
    /** A tap on empty board says where the Leading Model goes, when a Deploy is being picked. */
    tapEnd(world: Point): boolean {
      if (picked === null) return false;
      aim(onMap(options.view(), world));
      return true;
    },
    turnable: () => {
      opened();
      return picked !== null && turns(picked);
    },
    /** Turns the Leading Model where it will be set; false where it is round. */
    turn(step: number): boolean {
      if (picked === null || !turns(picked)) return false;
      facing = turned(facing, step);
      if (aimed !== null) aim(aimed);
      return true;
    },
  };
}

/** Bumped as a Deploy opens or closes, which the plain value cannot say. */
function createBump() {
  const [opened, setOpened] = createSignal(0, { ownedWrite: true });
  return { opened, bump: () => void setOpened((count) => count + 1) };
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
  /**
   * The edges, how far a Leading Model gets from where it starts on them, and what the command
   * sends for the spot. The engine moves the start lines out by the Base's reach, whichever way it
   * ends up facing, so an oval or cross starts off the table by its full length.
   */
  const pickOf = (unit: number, to: Point | null, facing: number, via: DeployVia) => {
    // The edges and the reach do not depend on the spot: any one tells them.
    const spot = to ?? { x: 0, y: 0 };
    const found = checkOf(unit, spot, via, facing);
    const base = baseOf(unit);
    const sent = { via, to: spot, placed: false };
    const none: DeployPick = { edges: [], reach: null, zones: [], ghost: null };
    if (found.kind !== "ok") return { pick: none, sent };
    const { from, within, placed, in_zone } = found.check;
    // A Model set down has no way in: its ghost draws no line.
    const start = placed ? found.check.to : from;
    const ghost =
      to === null || start === null || base === null
        ? null
        : { at: found.check.to, from: start, base, facing, ok: within && !in_zone };
    const pick: DeployPick = { ...deployArea(found.check), ghost };
    return { pick, sent: { via: found.check.via, to: found.check.to, placed } };
  };
  return { baseOf, checkOf, pickOf };
}

/**
 * What the engine measured for the Deploy: the best start and the length from it, or for a Unit
 * set down, its range, and whether it ends in an enemy Zone of Influence. Walls are left to
 * Confirm. A Deploy never removes Models for Coherency: the engine refuses it instead (rules
 * 8.5.5), so it has no warning.
 */
function deployPreview(checked: Checked): Preview {
  if (checked.kind === "failed") return { lines: [checked.message], ready: false, lost: [] };
  const preview = reachPreview(checked.check);
  if (!checked.check.in_zone) return preview;
  const lines = [...preview.lines, rejectionMessage({ engine: "in_zone_of_influence" })];
  return { ...preview, lines, ready: false };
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
