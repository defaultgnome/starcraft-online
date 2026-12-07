import type { JSX } from "@solidjs/web";
import { onSettled } from "solid-js";
import { IconButton } from "../ui/IconButton";

/** A phone bottom sheet. Not modal: the board above it stays usable. */
export function Sheet(props: { title: string; onClose(): void; children: JSX.Element }) {
  onSettled(() => {
    const onKey = (event: KeyboardEvent) => {
      if (event.key === "Escape") props.onClose();
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  });

  return (
    <section
      class={[
        "panel !bg-bg1 fixed inset-x-0 z-20 flex max-h-[60vh] flex-col md:hidden",
        "bottom-[calc(60px+env(safe-area-inset-bottom))]",
      ]}
      aria-label={props.title}
    >
      <div class="head flex-none !flex-nowrap !px-3 !py-2">
        <h2 class="h2 min-w-0 truncate text-sm">{props.title}</h2>
        <IconButton icon="close" label="Close" onClick={() => props.onClose()} />
      </div>
      <div class="flex min-h-0 flex-1 flex-col gap-2 overflow-y-auto p-3">{props.children}</div>
    </section>
  );
}
