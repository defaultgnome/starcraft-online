// Board colours from the theme's CSS variables (ADR-0024): no literals here.
import type { GameView, PlayerColour, TerrainKind } from "../../gen/engine";

export type Seat = "own" | "red";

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
  seat: Record<Seat, SeatColours>;
}

/** "blue" is the theme's own colour. With no colour chosen yet, seat 1 is red. */
export function seatOf(colour: PlayerColour | null, owner: number): Seat {
  if (colour === "red") return "red";
  if (colour === "blue") return "own";
  return owner === 1 ? "red" : "own";
}

export function ownerColours(palette: BoardPalette, view: GameView, owner: number): SeatColours {
  return palette.seat[seatOf(view.players?.[owner]?.colour ?? null, owner)];
}

/** `red_probe` is an element of class `p2`, the theme's red. */
export function readBoardPalette(root: Element, red_probe: Element): BoardPalette {
  const style = getComputedStyle(root);
  const token = (name: string): string => style.getPropertyValue(name).trim();
  const seatColours = (element: Element): SeatColours => {
    const own = getComputedStyle(element);
    return {
      fill: own.getPropertyValue("--e2").trim(),
      edge: own.getPropertyValue("--e3").trim(),
    };
  };
  return {
    field: token("--bg1"),
    field_edge: token("--e2"),
    grid: token("--e0"),
    grid_inch: token("--e1"),
    text: token("--t1"),
    selection: token("--ehi"),
    access: token("--ce"),
    ok: token("--ok"),
    bad: token("--bad"),
    reach: token("--ok"),
    hint: token("--eq"),
    kind: {
      wall: token("--t2"),
      platform: token("--e3"),
      ramp: token("--eq"),
      grass: token("--ok"),
    },
    seat: { own: seatColours(root), red: seatColours(red_probe) },
  };
}
