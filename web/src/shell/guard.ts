// Who may see which path, and what frames it. Pure, so it tests without a DOM.

/** The only routes reachable signed out (`/dev/*` too). */
export const public_paths: readonly string[] = ["/sign-in", "/register", "/reset", "/verify"];

// Signed in, these have nothing to offer. `/reset` and `/verify` are email links and still work.
const signed_out_only: readonly string[] = ["/sign-in", "/register"];
const home = "/play";
const anywhere = "http://local.invalid";

export type Section = "play" | "lists" | "leaderboard" | "history" | "profile";

const sections: Record<string, Section> = {
  play: "play",
  game: "play",
  lists: "lists",
  leaderboard: "leaderboard",
  history: "history",
  profile: "profile",
  settings: "profile",
  users: "profile",
};

export function isPublic(pathname: string): boolean {
  return public_paths.includes(pathname) || pathname.startsWith("/dev/");
}

/** Where to go instead of `pathname`, or `null` to show it. */
export function redirectFor(
  pathname: string,
  search: string,
  signed_in: boolean,
  signed_out_on_purpose: boolean,
  remembered: string | null = null,
): string | null {
  // `/` is where Discord sign-in lands, so the page it left from is picked up here.
  if (pathname === "/") {
    if (!signed_in || remembered === null) return home + search;
    return nextPath(`?next=${encodeURIComponent(remembered)}`);
  }
  if (signed_in) return signed_out_only.includes(pathname) ? nextPath(search) : null;
  if (isPublic(pathname)) return null;
  if (signed_out_on_purpose) return "/sign-in";
  return `/sign-in?next=${encodeURIComponent(pathname + search)}`;
}

/** The `?next=` of a sign-in URL, if it stays on this site: whoever made the link chose it. */
export function nextPath(search: string): string {
  const next = new URLSearchParams(search).get("next");
  if (!next?.startsWith("/")) return home;
  const url = new URL(next, anywhere);
  const local = url.origin === anywhere && !url.pathname.startsWith("//");
  // `/` redirects by way of this function: sending someone back there would never settle.
  if (!local || url.pathname === "/" || signed_out_only.includes(url.pathname)) return home;
  return url.pathname + url.search + url.hash;
}

/** Where `?next=` waits while the browser is away at Discord (`sessionStorage`). */
export const next_key = "sc_next";

/** Called on the way out. A failed try comes back without `?next=`: that keeps the old one. */
export function rememberNext(storage: Storage, search: string): void {
  const query = new URLSearchParams(search);
  if (query.has("next")) storage.setItem(next_key, nextPath(search));
  else if (!query.has("failure")) storage.removeItem(next_key);
}

/** Whether the header (and on a phone the tab bar) surrounds the page. */
export function chromeFor(pathname: string, phone: boolean): boolean {
  if (public_paths.includes(pathname) || pathname === "/dev/gallery") return false;
  return !(isGame(pathname) && phone);
}

/** The app header: part of the chrome, unless a phone screen brings its own bar. */
export function headerFor(pathname: string, phone: boolean): boolean {
  return chromeFor(pathname, phone) && !(phone && pathname.startsWith("/settings"));
}

/** Whether the disclaimer footer ends the page: everywhere but the game screen and gallery. */
export function footerFor(pathname: string): boolean {
  return !isGame(pathname) && pathname !== "/dev/gallery";
}

export function sectionOf(pathname: string): Section | null {
  if (pathname === "/dev/game") return "play";
  return sections[pathname.split("/")[1] ?? ""] ?? null;
}

function isGame(pathname: string): boolean {
  return pathname.startsWith("/game/") || pathname === "/dev/game";
}
