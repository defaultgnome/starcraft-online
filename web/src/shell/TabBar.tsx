import { useLocation } from "@solidjs/router";
import { For } from "solid-js";
import { paths } from "../router";
import { Icon } from "../ui/Icon";
import { sectionOf } from "./guard";
import { usePlayTabHref } from "./use-my-table";

const tabs = [
  { section: "play", icon: "play", label: "Play", href: () => paths.play() },
  { section: "lists", icon: "lists", label: "Lists", href: () => paths.lists() },
  { section: "leaderboard", icon: "ranks", label: "Ranks", href: () => paths.leaderboard() },
  { section: "history", icon: "history", label: "History", href: () => paths.history() },
  { section: "profile", icon: "profile", label: "Profile", href: () => paths.profile() },
] as const;

/** Phone only. Sticky and in flow, 78px tall: it never covers the end of a page. */
export function TabBar() {
  const location = useLocation();
  const playHref = usePlayTabHref();
  return (
    <nav class="tbar" aria-label="Main">
      <For each={tabs}>
        {(tab) => (
          <a
            href={tab.section === "play" ? playHref() : tab.href()}
            aria-current={sectionOf(location.pathname) === tab.section ? "page" : undefined}
            class={{ on: sectionOf(location.pathname) === tab.section }}
          >
            <Icon name={tab.icon} size={22} />
            {tab.label}
          </a>
        )}
      </For>
    </nav>
  );
}
