import { For, onSettled } from "solid-js";
import { settings } from "../data/settings";
import { Icon } from "../ui/Icon";
import { keyLabel } from "./key-label";
import { onBoardSurface, toggleTool, tool_list, toolForKey, tools } from "./tools";

/** The tools segment, and the keys that drive it while it is on screen. */
export function ToolsBar() {
  onSettled(() => {
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });

  return (
    <div class="seg" role="toolbar" aria-label="Table tools">
      <For each={tool_list}>
        {(item) => {
          const key = () => keyLabel(settings().controls[item.tool]);
          return (
            <button
              type="button"
              class={["max-md:!h-11 max-md:!w-11", { on: tools()[item.tool] }]}
              aria-pressed={tools()[item.tool] ? "true" : "false"}
              aria-label={item.label}
              title={`${item.label} (${key()})`}
              onClick={() => toggleTool(item.tool)}
            >
              <Icon name={item.icon} size={20} />
              <span class="k max-md:hidden">{key()}</span>
            </button>
          );
        }}
      </For>
    </div>
  );
}

function onKey(event: KeyboardEvent): void {
  const target = event.target instanceof Element ? event.target : null;
  const tool = toolForKey(settings().controls, {
    code: event.code,
    in_input: !!target?.closest("input, textarea, select, [contenteditable]"),
    on_board: onBoardSurface(target),
    modified: event.metaKey || event.ctrlKey || event.altKey || event.shiftKey || event.repeat,
  });
  if (tool === null) return;
  event.preventDefault();
  toggleTool(tool);
}
