// The ≡ menu at the left of the match bar: the way out of the game, and what used to sit beside
// the clock. A native popover, like the account menu: light dismiss and Escape for free.
import type { JSX } from "@solidjs/web";
import { paths } from "../router";
import { Icon } from "../ui/Icon";

export const game_menu_id = "game-menu";

export function GameMenu(props: { children?: JSX.Element }) {
  let menu: HTMLDivElement | undefined;
  return (
    <>
      <button
        type="button"
        popovertarget={game_menu_id}
        aria-label="Game menu"
        aria-haspopup="menu"
        class={[
          "border-e1 flex w-12 flex-none items-center justify-center",
          "border-0 border-r bg-transparent p-0 max-md:w-11",
        ]}
      >
        <Icon name="lists" size={20} />
      </button>
      {/* biome-ignore lint/a11y/useKeyWithClickEvents: the entries are real buttons and links */}
      <div
        ref={(element) => {
          menu = element;
        }}
        id={game_menu_id}
        popover="auto"
        role="menu"
        aria-label="Game menu"
        class="pmenu before:!hidden !fixed !top-14 !left-2 right-auto bottom-auto m-0 w-60 p-0 py-1"
        // Every entry does its thing and gets out of the way (a dialog opens on top).
        onClick={(event) => {
          if ((event.target as Element).closest('[role="menuitem"]')) menu?.hidePopover();
        }}
      >
        <a role="menuitem" class="pm-i" href={paths.play()}>
          <Icon name="back" />
          Back to Play
        </a>
        {props.children}
        <div class="pm-sep" />
        <a role="menuitem" class="pm-i" href={paths.settings()}>
          <Icon name="settings" />
          Settings
        </a>
      </div>
    </>
  );
}

/** One entry of the menu that does something. */
export function MenuButton(props: { label: string; danger?: boolean; onClick(): void }) {
  return (
    <button
      type="button"
      role="menuitem"
      class={["pm-i w-full border-0", props.danger ? "danger" : "bg-transparent"]}
      onClick={() => props.onClick()}
    >
      {props.label}
    </button>
  );
}
