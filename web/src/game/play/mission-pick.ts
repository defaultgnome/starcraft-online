// A mission action being picked: the Marker, and for Sabotage which way.
import { byId } from "../../data/ids";
import type { GameView, Unit } from "../../gen/engine";
import { createHeld, type Menu } from "./menu";
import type { Staged } from "./staged";

export interface MissionPickOptions {
  view: () => GameView;
  stage: (staged: Staged | null) => void;
}

export type MissionKind = "sabotage" | "gather";

interface Pick {
  unit: number;
  kind: MissionKind;
  /** Indices into the view's Markers, nearest first. */
  markers: number[];
  marker: number | null;
  down: boolean;
}

export function createMissionPick(options: MissionPickOptions) {
  const held = createHeld<Pick>();
  const update = (next: Pick) => {
    held.set(next);
    const { unit, kind, marker, down } = next;
    if (marker === null) return;
    const action = kind === "gather" ? kind : down ? "sabotage_down" : "sabotage_up";
    options.stage({ kind: "mission_action", unit, marker, action });
  };
  const change = (part: Partial<Pick>) => {
    const pick = held.now();
    if (pick !== null) update({ ...pick, ...part });
  };

  return {
    start(unit: number, kind: MissionKind) {
      const markers = nearestMarkers(options.view(), unit);
      held.set({ unit, kind, markers, marker: null, down: false });
    },
    drop: () => held.set(null),
    menu(): Menu | null {
      const pick = held.read();
      if (pick === null) return null;
      const ways = ["Up", "Down"].map((label, at) => ({
        label,
        selected: pick.down === (at === 1),
        choose: () => change({ down: at === 1 }),
        fires: false as const,
      }));
      const markers = pick.markers.map((marker) => ({
        label: `Mission Marker ${marker + 1}`,
        selected: pick.marker === marker,
        choose: () => change({ marker }),
        fires: false as const,
      }));
      const rows = pick.kind === "sabotage" ? [ways, markers] : [markers];
      return { rows, note: pick.marker === null ? "Pick a Mission Marker." : null };
    },
  };
}

function nearestMarkers(view: GameView, unit: number): number[] {
  const own = byId(view.units, unit);
  return (view.markers ?? [])
    .map((marker, index) => ({ index, marker }))
    .filter(({ marker }) => marker.on_battlefield)
    .map(({ index, marker }) => ({ index, distance: distanceTo(own, marker.position) }))
    .sort((a, b) => a.distance - b.distance)
    .map(({ index }) => index);
}

function distanceTo(unit: Unit | undefined, at: { x: number; y: number }): number {
  const distances = (unit?.models ?? []).map(({ position }) =>
    Math.hypot(position.x - at.x, position.y - at.y),
  );
  return Math.min(...distances);
}
