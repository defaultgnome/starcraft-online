// Canvas colours come from the faction theme's CSS variables (ADR-0024): no literals here.
import type { TerrainKind } from "../schema";

export interface Palette {
  background: string;
  field: string;
  field_edge: string;
  grid: string;
  grid_inch: string;
  text: string;
  selection: string;
  access: string;
  ok: string;
  bad: string;
  /** Split lines and other hints. */
  hint: string;
  kind: Record<TerrainKind, string>;
}

export function readPalette(element: Element): Palette {
  const style = getComputedStyle(element);
  const token = (name: string): string => style.getPropertyValue(name).trim();
  return {
    background: token("--bg0"),
    field: token("--bg1"),
    field_edge: token("--e2"),
    grid: token("--e0"),
    grid_inch: token("--e1"),
    text: token("--t1"),
    selection: token("--ehi"),
    access: token("--ce"),
    ok: token("--ok"),
    bad: token("--bad"),
    hint: token("--eq"),
    kind: {
      wall: token("--t2"),
      platform: token("--e3"),
      ramp: token("--eq"),
      grass: token("--ok"),
    },
  };
}
