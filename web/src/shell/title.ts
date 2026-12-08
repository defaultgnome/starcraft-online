import { createEffect } from "solid-js";

export function tabTitle(page: string): string {
  return `${page} · StarCraft Online`;
}

/** Names the browser tab. Pass an accessor when the name arrives with the data. */
export function useTitle(page: string | (() => string)): void {
  createEffect(
    () => (typeof page === "function" ? page() : page),
    (name) => {
      document.title = tabTitle(name);
    },
  );
}
