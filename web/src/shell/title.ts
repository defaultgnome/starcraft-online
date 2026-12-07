import { createEffect } from "solid-js";

/** Names the browser tab. Pass an accessor when the name arrives with the data. */
export function useTitle(page: string | (() => string)): void {
  createEffect(
    () => (typeof page === "function" ? page() : page),
    (name) => {
      document.title = `${name} · StarCraft Online`;
    },
  );
}
