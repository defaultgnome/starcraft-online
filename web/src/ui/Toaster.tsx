import { For } from "solid-js";
import { toasts } from "./toast";

export function Toaster() {
  return (
    <div
      role="status"
      class="pointer-events-none fixed right-4 bottom-24 z-50 flex flex-col gap-3 md:bottom-4"
    >
      <For each={toasts()}>
        {(entry) => (
          <div
            class={["panel bg-bg1 max-w-80 px-5 py-3", entry.kind === "error" ? "st-eq" : "st-ok"]}
          >
            {entry.message}
          </div>
        )}
      </For>
    </div>
  );
}
