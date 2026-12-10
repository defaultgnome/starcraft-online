// The board tools. The board (canvas) reads `tools()`; the toolbar and keys write it.
import { createSignal } from "solid-js";
import type { SettingsControls } from "../gen/api";
import type { IconName } from "../ui/icons";

/** Named as the key bindings in Settings (`effects` there is legacy, unused). */
export type Tool = Exclude<keyof SettingsControls, "effects">;

export const tool_list: readonly { tool: Tool; label: string; icon: IconName }[] = [
  { tool: "ruler", label: "Ruler", icon: "ruler" },
  { tool: "line_of_sight", label: "Line of sight", icon: "line-of-sight" },
  { tool: "grid", label: "Grid", icon: "grid" },
  { tool: "zones", label: "Zones of Influence", icon: "zones" },
];

const [tools, setTools] = createSignal<Readonly<Record<Tool, boolean>>>({
  ruler: false,
  line_of_sight: false,
  grid: false,
  zones: false,
});

export { tools };

export function toggleTool(tool: Tool): void {
  setTools((on) => ({ ...on, [tool]: !on[tool] }));
}

export interface KeyPress {
  code: string;
  in_input: boolean;
  on_board: boolean;
  modified: boolean;
}

/** Focus is on the board itself (section or canvas), not a button inside it such as a petal. */
export function onBoardSurface(target: Element | null): boolean {
  return target?.matches("[data-board], [data-board] canvas") ?? false;
}

/** The tool a key press toggles. Tab moves focus everywhere but on the board surface. */
export function toolForKey(controls: Pick<SettingsControls, Tool>, press: KeyPress): Tool | null {
  if (press.in_input || press.modified) return null;
  if (press.code === "Tab" && !press.on_board) return null;
  return tool_list.find(({ tool }) => controls[tool] === press.code)?.tool ?? null;
}
