// Whether the map canvas ignores wheel zoom; kept in this browser.
import { createSignal } from "solid-js";

const storage_key = "sc.maps.zoom_locked";

const [zoom_locked, setLocked] = createSignal(stored());

export { zoom_locked };

export function setZoomLocked(locked: boolean): void {
  setLocked(locked);
  try {
    localStorage.setItem(storage_key, String(locked));
  } catch {
    // Storage blocked or full: the lock still holds for this tab.
  }
}

function stored(): boolean {
  try {
    return localStorage.getItem(storage_key) === "true";
  } catch {
    return false;
  }
}
