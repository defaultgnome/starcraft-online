import { describe, expect, it } from "vitest";
import {
  chromeFor,
  footerFor,
  headerFor,
  isPublic,
  next_key,
  nextPath,
  redirectFor,
  rememberNext,
  sectionOf,
} from "./guard";

describe("nextPath", () => {
  it("returns a local path with its query", () => {
    expect(nextPath("?next=%2Flists%2F3%3Fa%3D1")).toBe("/lists/3?a=1");
  });

  it("falls back to play for anything that could leave the site or loop", () => {
    const bad = ["", "?next=https://evil.test", "?next=//evil.test", "?next=/%5Cevil.test"];
    bad.push("?next=/%09/evil.test", "?next=/..//evil.test", "?next=lists", "?next=/sign-in");
    bad.push("?next=/", "?next=/%3Fx");
    for (const search of bad) expect(nextPath(search)).toBe("/play");
  });
});

describe("rememberNext", () => {
  it("keeps the page across Discord, and through a failed try", () => {
    const items = new Map<string, string>();
    const storage = {
      setItem: (key: string, value: string) => items.set(key, value),
      removeItem: (key: string) => items.delete(key),
    } as unknown as Storage;
    rememberNext(storage, "?next=%2Flists");
    rememberNext(storage, "?failure=forbidden");
    expect(items.get(next_key)).toBe("/lists");
    rememberNext(storage, "");
    expect(items.has(next_key)).toBe(false);
  });
});

describe("redirectFor", () => {
  it("returns a signed-in player at the root to the remembered local page", () => {
    expect(redirectFor("/", "", true, false, "/lists/3")).toBe("/lists/3");
    expect(redirectFor("/", "", true, false, "//evil.test")).toBe("/play");
    expect(redirectFor("/", "", false, false, "/lists/3")).toBe("/play");
  });

  it("never sends the root back to itself", () => {
    for (const next of ["/", "/?x"]) expect(redirectFor("/", "", true, false, next)).toBe("/play");
  });

  it("sends the root to play, keeping the query", () => {
    expect(redirectFor("/", "?signedout", false, false)).toBe("/play?signedout");
  });

  it("sends a signed-out visitor to sign in, remembering where they were going", () => {
    const to = redirectFor("/lists/3", "?a=1", false, false);
    expect(to).toBe("/sign-in?next=%2Flists%2F3%3Fa%3D1");
  });

  it("forgets the page after an explicit sign out", () => {
    expect(redirectFor("/profile", "", false, true)).toBe("/sign-in");
  });

  it("remembers the page when the session ends mid-visit", () => {
    expect(redirectFor("/profile", "", false, false)).toBe("/sign-in?next=%2Fprofile");
  });

  it("leaves public pages alone when signed out", () => {
    for (const path of ["/sign-in", "/register", "/reset", "/verify", "/dev/game"]) {
      expect(redirectFor(path, "", false, false)).toBeNull();
    }
  });

  it("moves a signed-in user off sign in and register, but not off email links", () => {
    expect(redirectFor("/sign-in", "?next=%2Fhistory", true, false)).toBe("/history");
    expect(redirectFor("/register", "", true, false)).toBe("/play");
    expect(redirectFor("/verify", "?token=x", true, false)).toBeNull();
    expect(redirectFor("/reset", "?token=x", true, false)).toBeNull();
  });
});

describe("an invite link opened signed out", () => {
  const search = "?table=3&code=ABCD-EFGH";

  it("is where signing in, or creating an account, ends", () => {
    const to = redirectFor("/play", search, false, false);
    const query = to?.slice("/sign-in".length) ?? "";
    // The sign in and register pages link to each other with their query kept.
    for (const page of ["/sign-in", "/register"]) {
      expect(redirectFor(page, query, true, false)).toBe(`/play${search}`);
    }
  });
});

describe("an invite link and Discord sign in", () => {
  const search = "?table=3&code=ABCD-EFGH";

  it("survives the round trip through `/`", () => {
    const to = redirectFor("/play", search, false, false);
    const store = new Map<string, string>();
    const storage = {
      setItem: (key: string, value: string) => store.set(key, value),
      removeItem: (key: string) => store.delete(key),
    } as unknown as Storage;
    rememberNext(storage, to?.slice("/sign-in".length) ?? "");
    expect(redirectFor("/", "", true, false, store.get(next_key) ?? null)).toBe(`/play${search}`);
  });
});

describe("isPublic", () => {
  it("does not treat a lookalike as public", () => {
    expect(isPublic("/devices")).toBe(false);
  });
});

describe("chromeFor", () => {
  it("has no header or tab bar on auth pages and the gallery", () => {
    for (const path of ["/sign-in", "/verify", "/dev/gallery"]) {
      expect(chromeFor(path, false)).toBe(false);
    }
  });

  it("drops them on the game screen only on a phone", () => {
    expect(chromeFor("/game/4", false)).toBe(true);
    expect(chromeFor("/game/4", true)).toBe(false);
    expect(chromeFor("/dev/game", true)).toBe(false);
    expect(chromeFor("/play", true)).toBe(true);
  });
});

describe("headerFor", () => {
  it("leaves the phone settings screens to their own bar", () => {
    expect(headerFor("/settings", true)).toBe(false);
    expect(headerFor("/settings/audio", true)).toBe(false);
    expect(headerFor("/settings", false)).toBe(true);
    expect(headerFor("/play", true)).toBe(true);
    expect(headerFor("/sign-in", false)).toBe(false);
  });
});

describe("footerFor", () => {
  it("frames the app and auth pages with the disclaimer", () => {
    const paths = ["/play", "/lists/3", "/settings", "/sign-in", "/register", "/verify", "/reset"];
    for (const path of paths) {
      expect(footerFor(path)).toBe(true);
    }
  });

  it("stays off the dev gallery", () => {
    expect(footerFor("/dev/gallery")).toBe(false);
  });

  it("stays off the game screen, on any device", () => {
    expect(footerFor("/game/4")).toBe(false);
    expect(footerFor("/dev/game")).toBe(false);
  });
});

describe("sectionOf", () => {
  it("maps a path to the nav entry that owns it", () => {
    expect(sectionOf("/play/table")).toBe("play");
    expect(sectionOf("/game/4")).toBe("play");
    expect(sectionOf("/lists/new")).toBe("lists");
    expect(sectionOf("/users/2")).toBe("profile");
    expect(sectionOf("/settings/audio")).toBe("profile");
    expect(sectionOf("/nowhere")).toBeNull();
  });
});
