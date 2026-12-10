// The board's keys: Esc, Space (held to pan, tapped on its own) and F to fit.

/** Settings has no binding for fit. */
const fit_key = "KeyF";

export function createBoardKeys(actions: {
  abort: () => void;
  fit: () => void;
  /** Space pressed and released with no pointer press in between. */
  spaceTap?: () => void;
  /** Space held or let go. */
  onSpace?: (held: boolean) => void;
}) {
  let space_held = false;
  let panned = false;
  const down = (event: KeyboardEvent) => {
    if (event.code === "Escape") return actions.abort();
    if (event.code === fit_key && (onBoard(event) || onButton(event))) return actions.fit();
    if (!onBoard(event)) return;
    if (event.code === "Space") {
      if (!space_held) panned = false;
      space_held = true;
      actions.onSpace?.(true);
      event.preventDefault();
    }
  };
  const up = (event: KeyboardEvent) => {
    if (event.code !== "Space") return;
    // Some browsers click a focused button on release.
    if (space_held) event.preventDefault();
    const tapped = space_held && !panned && onBoard(event);
    space_held = false;
    actions.onSpace?.(false);
    if (tapped) actions.spaceTap?.();
  };
  // A key released while the window had no focus never reaches keyup.
  const blur = () => {
    space_held = false;
    actions.onSpace?.(false);
  };
  const listen = (): (() => void) => {
    window.addEventListener("keydown", down);
    window.addEventListener("keyup", up);
    window.addEventListener("blur", blur);
    return () => {
      window.removeEventListener("keydown", down);
      window.removeEventListener("keyup", up);
      window.removeEventListener("blur", blur);
    };
  };
  const notePointer = () => {
    panned = true;
  };
  return { listen, spaceHeld: () => space_held, notePointer };
}

/** F has no meaning on a button, so one that kept focus after a click does not swallow it. */
function onButton(event: KeyboardEvent): boolean {
  if (event.metaKey || event.ctrlKey || event.altKey) return false;
  return event.target instanceof Element && !!event.target.closest("button");
}

/**
 * A key meant for the board: from inside it or from nowhere, unmodified, and not typing. A
 * focused button inside the board counts, so the keys still work after a click on fit.
 */
function onBoard(event: KeyboardEvent): boolean {
  if (event.metaKey || event.ctrlKey || event.altKey) return false;
  const target = event.target instanceof Element ? event.target : null;
  if (target === document.body) return true;
  if (target?.closest("input, textarea, select, [contenteditable]")) return false;
  return !!target?.closest("[data-board]");
}
