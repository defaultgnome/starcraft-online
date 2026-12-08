// The tab's icon: a hexagon in the theme's colour, or the other one on your turn (H8).
import { createEffect, createSignal } from "solid-js";
import { faction } from "../theme";

const size_px = 32;

const [turn, setTurn] = createSignal(false, { ownedWrite: true });

export function showTurnFavicon(on: boolean): void {
  setTurn(on);
}

/** Once, in the shell: draws the icon, and again when the theme or the turn changes. */
export function useFavicon(): void {
  createEffect(
    () => [faction(), turn()] as const,
    ([, yours]) => draw(yours ? "--ce" : "--e3"),
  );
}

function draw(token: string): void {
  const canvas = document.createElement("canvas");
  canvas.width = size_px;
  canvas.height = size_px;
  const context = canvas.getContext("2d");
  if (context === null) return;
  context.fillStyle = getComputedStyle(document.documentElement).getPropertyValue(token);
  context.beginPath();
  const half = size_px / 2;
  for (let corner = 0; corner < 6; corner += 1) {
    const angle = (Math.PI / 3) * corner - Math.PI / 2;
    context.lineTo(half + half * Math.cos(angle), half + half * Math.sin(angle));
  }
  context.fill();
  iconLink().href = canvas.toDataURL("image/png");
}

function iconLink(): HTMLLinkElement {
  const found = document.querySelector<HTMLLinkElement>('link[rel="icon"]');
  if (found !== null) return found;
  const link = document.createElement("link");
  link.rel = "icon";
  document.head.append(link);
  return link;
}
