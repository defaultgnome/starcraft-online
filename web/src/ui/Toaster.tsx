import { createEffect, For } from "solid-js";
import { toasts } from "./toast";

export function Toaster() {
  let stack: HTMLDivElement | undefined;
  // A modal dialog sits in the top layer, above any z-index. Re-showing a popover on each change
  // puts the stack above whatever dialog is open.
  createEffect(
    () => toasts(),
    (list) => {
      if (stack?.matches(":popover-open")) stack.hidePopover();
      if (list.length > 0) stack?.showPopover();
    },
  );
  return (
    <div
      ref={(element) => {
        stack = element;
      }}
      popover="manual"
      role="status"
      class={[
        "pointer-events-none fixed inset-auto right-4 bottom-24 m-0 flex flex-col gap-3",
        "overflow-visible border-0 bg-transparent p-0 md:bottom-4",
      ]}
    >
      <For each={toasts()}>
        {(entry) => (
          <div
            role={entry.kind === "error" ? "alert" : undefined}
            class={["panel bg-bg1 max-w-80 px-5 py-3", entry.kind === "error" ? "st-eq" : "st-ok"]}
          >
            {entry.message}
          </div>
        )}
      </For>
    </div>
  );
}
