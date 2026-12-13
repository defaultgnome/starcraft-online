// What every canvas needs of its element: its size, the pixel ratio, and a backing store to match.

/** Calls `resize` with the element's content size, until the returned function is called. */
export function watchSize(element: Element, resize: (width: number, height: number) => void) {
  const observer = new ResizeObserver(([entry]) => {
    if (entry !== undefined) resize(entry.contentRect.width, entry.contentRect.height);
  });
  observer.observe(element);
  return () => observer.disconnect();
}

/** A zoom or a move to another screen changes the pixel ratio: calls `onChange` then. */
export function watchRatio(onChange: () => void): () => void {
  let query: MediaQueryList | null = null;
  const changed = () => {
    onChange();
    watch();
  };
  const watch = () => {
    query = matchMedia(`(resolution: ${window.devicePixelRatio}dppx)`);
    query.addEventListener("change", changed, { once: true });
  };
  watch();
  return () => query?.removeEventListener("change", changed);
}

/** Sizes the backing store in device pixels for a CSS size. */
export function sizeBackingStore(canvas: HTMLCanvasElement, width: number, height: number) {
  const ratio = window.devicePixelRatio;
  canvas.width = Math.round(width * ratio);
  canvas.height = Math.round(height * ratio);
}
