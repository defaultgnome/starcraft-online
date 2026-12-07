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
): string | null {
  if (pathname === "/") return home + search;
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
  if (!local || signed_out_only.includes(url.pathname)) return home;
  return url.pathname + url.search + url.hash;
}

/** Whether the header (and on a phone the tab bar) surrounds the page. */
export function chromeFor(pathname: string, phone: boolean): boolean {
  if (public_paths.includes(pathname) || pathname === "/dev/gallery") return false;
  const game = pathname.startsWith("/game/") || pathname === "/dev/game";
  return !(game && phone);
}

/** The app header: part of the chrome, unless a phone screen brings its own bar. */
export function headerFor(pathname: string, phone: boolean): boolean {
  return chromeFor(pathname, phone) && !(phone && pathname.startsWith("/settings"));
}

export function sectionOf(pathname: string): Section | null {
  if (pathname === "/dev/game") return "play";
  return sections[pathname.split("/")[1] ?? ""] ?? null;
}
