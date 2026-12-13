// Board colours from CSS variables a theme does not change (ADR-0024): no literals here.
import type { GameView, PlayerColour, TerrainKind } from "../../gen/engine";
import { readPalette } from "../../maps/page/palette";

export interface SeatColours {
  fill: string;
  edge: string;
}

export interface BoardPalette {
  field: string;
  field_edge: string;
  grid: string;
  grid_inch: string;
  text: string;
  selection: string;
  access: string;
  ok: string;
  bad: string;
  reach: string;
  hint: string;
  kind: Record<TerrainKind, string>;
  seat: Record<PlayerColour, SeatColours>;
}

/** With no colour chosen yet, seat 1 is red. */
export function seatOf(colour: PlayerColour | null, owner: number): PlayerColour {
  return colour ?? (owner === 1 ? "red" : "blue");
}

export function ownerColours(palette: BoardPalette, view: GameView, owner: number): SeatColours {
  return palette.seat[seatOf(view.players?.[owner]?.colour ?? null, owner)];
}

export function readBoardPalette(root: Element): BoardPalette {
  const palette = readPalette(root);
  const style = getComputedStyle(root);
  const seatColours = (colour: PlayerColour): SeatColours => ({
    fill: style.getPropertyValue(`--seat-${colour}-fill`).trim(),
    edge: style.getPropertyValue(`--seat-${colour}-edge`).trim(),
  });
  return {
    ...palette,
    reach: palette.ok,
    seat: { blue: seatColours("blue"), red: seatColours("red") },
  };
}
