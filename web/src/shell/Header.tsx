import { useLocation } from "@solidjs/router";
import { For, Show } from "solid-js";
import { useSession } from "../data/session";
import { isPhone } from "../media";
import { paths } from "../router";
import { Avatar } from "../ui/Avatar";
import { IconButton } from "../ui/IconButton";
import { Logo } from "../ui/Logo";
import { AccountMenu, account_menu_id } from "./AccountMenu";
import { sectionOf } from "./guard";
import { usePlayTabHref } from "./use-my-table";

const links = [
  { section: "play", label: "Play", href: () => paths.play() },
  { section: "lists", label: "Lists", href: () => paths.lists() },
  { section: "leaderboard", label: "Leaderboard", href: () => paths.leaderboard() },
  { section: "history", label: "History", href: () => paths.history() },
] as const;

export function Header() {
  const session = useSession();
  return (
    <header class={["top !sticky top-0 z-10 shrink-0", { m: isPhone() }]}>
      <a href={paths.play()} aria-label="StarCraft Online, to Play" class="no-underline">
        <Logo variant="header" />
      </a>
      <Show when={!isPhone()}>
        <Nav />
      </Show>
      <Show when={session.user()}>
        {(user) => (
          <Show
            when={isPhone()}
            fallback={
              <>
                <button
                  type="button"
                  popovertarget={account_menu_id}
                  aria-label="Account menu"
                  aria-haspopup="menu"
                  class="flex border-0 bg-transparent p-0"
                >
                  <Avatar name={user().username} />
                </button>
                <AccountMenu user={user()} />
              </>
            }
          >
            <div class="flex items-center gap-2.5">
              {/* Disabled: there are no notifications to show. */}
              <IconButton icon="bell" label="Notifications (coming later)" size={18} disabled />
              <a href={paths.profile()} aria-label="Your profile" class="flex">
                <Avatar name={user().username} size="nav" />
              </a>
            </div>
          </Show>
        )}
      </Show>
    </header>
  );
}

function Nav() {
  const location = useLocation();
  const playHref = usePlayTabHref();
  return (
    <nav class="nav" aria-label="Main">
      <For each={links}>
        {(link) => (
          <a
            href={link.section === "play" ? playHref() : link.href()}
            aria-current={sectionOf(location.pathname) === link.section ? "page" : undefined}
            class={{ on: sectionOf(location.pathname) === link.section }}
          >
            {link.label}
          </a>
        )}
      </For>
    </nav>
  );
}
