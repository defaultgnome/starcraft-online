// The Unit images as the canvas draws them: each loaded once, on the first Unit that needs it.
import type { Unit } from "../../gen/engine";
import type { UnitImageLookup } from "./unit-images";

/** The loaded image of a Unit's look, or undefined for the plain filled Base. */
export type UnitImages = (unit: Unit) => CanvasImageSource | undefined;

interface Entry {
  element: HTMLImageElement;
  loaded: boolean;
}

/**
 * `onLoad` runs when an image arrives, so the board is painted again. The cache is bounded by the
 * image files in the build.
 */
export function createUnitImages(
  lookup: UnitImageLookup,
  onLoad: () => void,
  element: () => HTMLImageElement = () => new Image(),
): UnitImages {
  const entries = new Map<string, Entry>();
  const load = (url: string): Entry => {
    const entry = { element: element(), loaded: false };
    entries.set(url, entry);
    entry.element.onload = () => {
      entry.loaded = true;
      onLoad();
    };
    // The Base stays plain; the entry stays, so a broken file is asked for once.
    entry.element.onerror = () => console.warn(`A Unit image failed to load: ${url}`);
    entry.element.src = url;
    return entry;
  };
  return (unit) => {
    const url = lookup(unit.profile, unit.statuses.siege_mode);
    if (url === undefined) return undefined;
    const entry = entries.get(url) ?? load(url);
    return entry.loaded ? entry.element : undefined;
  };
}
