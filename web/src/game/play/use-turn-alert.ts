// In a game's page: names the tab, changes its icon and sounds when your turn arrives unseen.
import { createEffect, createSignal, onSettled } from "solid-js";
import { settings } from "../../data/settings";
import { showTurnFavicon } from "../../shell/favicon";
import { tabTitle, useTitle } from "../../shell/title";
import { turnAlert } from "./turn-alert";
import { playTurnSound } from "./turn-sound";

export function useTurnAlert(yours: () => boolean): void {
  const [hidden, setHidden] = createSignal(document.hidden);
  onSettled(() => {
    const changed = () => void setHidden(document.hidden);
    document.addEventListener("visibilitychange", changed);
    return () => {
      document.removeEventListener("visibilitychange", changed);
      showTurnFavicon(false);
      // The title's own effect is gone with this screen. A page that follows names itself after.
      document.title = tabTitle("Game");
    };
  });
  const [title, setTitle] = createSignal("Game");
  useTitle(title);
  createEffect(
    () => ({ hidden: hidden(), yours: yours() }),
    (now, before) => {
      const alert = turnAlert({ ...now, was_yours: before?.yours ?? false });
      setTitle(alert.title_prefix ?? "Game");
      showTurnFavicon(alert.favicon === "turn");
      if (alert.sound) playTurnSound(settings());
    },
  );
}
