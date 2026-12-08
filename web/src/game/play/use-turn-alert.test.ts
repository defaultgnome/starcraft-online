import { createRoot, flush } from "solid-js";
import { afterEach, expect, it, vi } from "vitest";
import { useTurnAlert } from "./use-turn-alert";

// These reach for a real page as they load.
const favicon = vi.hoisted(() => ({ showTurnFavicon: vi.fn() }));
vi.mock("../../shell/favicon", () => favicon);
vi.mock("../../data/settings", () => ({ settings: () => ({}) }));
vi.mock("./turn-sound", () => ({ playTurnSound: () => {} }));

afterEach(() => vi.unstubAllGlobals());

it("puts the tab's name and icon back when the game's screen goes", () => {
  const tab = { hidden: true, title: "", addEventListener() {}, removeEventListener() {} };
  vi.stubGlobal("document", tab);
  const dispose = createRoot((dispose) => {
    useTurnAlert(() => true);
    return dispose;
  });
  flush();
  expect(tab.title).toBe("Your turn · StarCraft Online");
  expect(favicon.showTurnFavicon).toHaveBeenLastCalledWith(true);
  dispose();
  flush();
  expect(tab.title).toBe("Game · StarCraft Online");
  expect(favicon.showTurnFavicon).toHaveBeenLastCalledWith(false);
});
