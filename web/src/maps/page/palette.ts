// Canvas colours come from the `--map-*` CSS variables, the same under every theme (ADR-0024).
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
    background: token("--map-bg"),
    field: token("--map-field"),
    field_edge: token("--map-edge"),
    grid: token("--map-grid"),
    grid_inch: token("--map-grid-inch"),
    text: token("--map-text"),
    selection: token("--map-selection"),
    access: token("--map-access"),
    ok: token("--map-ok"),
    bad: token("--map-bad"),
    hint: token("--map-hint"),
    kind: {
      wall: token("--map-wall"),
      platform: token("--map-platform"),
      ramp: token("--map-hint"),
      grass: token("--map-ok"),
    },
  };
}
