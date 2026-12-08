// The board's keys: Esc, Space to pan and F to fit.

/** Settings has no binding for fit. */
const fit_key = "KeyF";

export function createBoardKeys(actions: { abort: () => void; fit: () => void }) {
  let space_held = false;
  const down = (event: KeyboardEvent) => {
    if (event.code === "Escape") return actions.abort();
    if (!onBoard(event)) return;
    if (event.code === "Space") {
      space_held = true;
      event.preventDefault();
    }
    if (event.code === fit_key) actions.fit();
  };
  const up = (event: KeyboardEvent) => {
    if (event.code !== "Space") return;
    // Some browsers click a focused button on release.
    if (space_held) event.preventDefault();
    space_held = false;
  };
  // A key released while the window had no focus never reaches keyup.
  const blur = () => {
    space_held = false;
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
  return { listen, spaceHeld: () => space_held };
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
