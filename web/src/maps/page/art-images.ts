// Map pictures for the canvas, fetched once per name from the dev endpoint.
import { mapArtUrl } from "../files";

const images = new Map<string, HTMLImageElement>();

/** The picture once it has loaded, else null; `onLoad` runs when a first request finishes. */
export function artImage(name: string, onLoad: () => void): HTMLImageElement | null {
  let image = images.get(name);
  if (image === undefined) {
    image = new Image();
    image.onload = onLoad;
    image.src = mapArtUrl(name);
    images.set(name, image);
  }
  return image.complete && image.naturalWidth > 0 ? image : null;
}

/** After an upload replaced the file: fetch it again on the next draw. */
export function forgetArt(name: string): void {
  images.delete(name);
}
