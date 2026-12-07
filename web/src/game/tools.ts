// The five board tools. The board (canvas) reads `tools()`; the toolbar and keys write it.
import { createSignal } from "solid-js";
import type { SettingsControls } from "../gen/api";
import type { IconName } from "../ui/icons";

/** Named as the key bindings in Settings. */
export type Tool = keyof SettingsControls;

export const tool_list: readonly { tool: Tool; label: string; icon: IconName }[] = [
  { tool: "ruler", label: "Ruler", icon: "ruler" },
  { tool: "line_of_sight", label: "Line of sight", icon: "line-of-sight" },
  { tool: "grid", label: "Grid", icon: "grid" },
  { tool: "effects", label: "Effect bubbles", icon: "effects" },
  { tool: "zones", label: "Starting zone of influence", icon: "zone" },
];

const [tools, setTools] = createSignal<Readonly<Record<Tool, boolean>>>({
  ruler: false,
  line_of_sight: false,
  grid: false,
  effects: false,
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

/** The tool a key press toggles. Tab moves focus everywhere but on the board. */
export function toolForKey(controls: SettingsControls, press: KeyPress): Tool | null {
  if (press.in_input || press.modified) return null;
  if (press.code === "Tab" && !press.on_board) return null;
  return tool_list.find(({ tool }) => controls[tool] === press.code)?.tool ?? null;
}

export function keyLabel(code: string): string {
  return code.replace(/^(Key|Digit)/, "");
}
