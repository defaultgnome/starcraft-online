import { useBeforeLeave } from "@solidjs/router";
import { createSignal, onSettled } from "solid-js";

/** Holds a navigation while there are unsaved changes, until the player decides. */
export function useUnsavedGuard(dirty: (to?: string | number) => boolean) {
  const [held, setHeld] = createSignal<{ retry: () => void } | null>(null);
  useBeforeLeave((event) => {
    if (event.defaultPrevented || !dirty(event.to)) return;
    event.preventDefault();
    setHeld({ retry: () => event.retry(true) });
  });
  // Reload and tab close skip the router: only the browser's own prompt can stop those.
  onSettled(() => {
    const warn = (event: BeforeUnloadEvent) => {
      if (dirty()) event.preventDefault();
    };
    window.addEventListener("beforeunload", warn);
    return () => window.removeEventListener("beforeunload", warn);
  });
  return {
    asking: () => held() !== null,
    stay: () => setHeld(null),
    leave: () => {
      const navigation = held();
      setHeld(null);
      navigation?.retry();
    },
  };
}
