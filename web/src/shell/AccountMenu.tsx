import { createSignal, Show } from "solid-js";
import { useLogout } from "../data/mutations";
import { useLeaderboard } from "../data/queries";
import { connection } from "../data/ws";
import type { Me } from "../gen/api";
import { paths } from "../router";
import { Avatar } from "../ui/Avatar";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";
import { new_issue_url } from "../ui/issue-report";
import { HexPattern } from "../ui/HexPattern";
import { Icon } from "../ui/Icon";
import type { IconName } from "../ui/icons";
import { menuIndex } from "./menu-keys";

export const account_menu_id = "account-menu";

const enabled_items = '[role="menuitem"]:not(:disabled)';

/** A native popover (light dismiss and Escape for free) under the header's avatar. */
export function AccountMenu(props: { user: Me }) {
  let menu: HTMLDivElement | undefined;
  const logout = useLogout();
  const [confirming, setConfirming] = createSignal(false);
  const items = () => [...(menu?.querySelectorAll<HTMLElement>(enabled_items) ?? [])];
  const close = () => menu?.hidePopover();
  const move = (event: KeyboardEvent) => {
    const all = items();
    const current = all.indexOf(document.activeElement as HTMLElement);
    const next = menuIndex(event.key, current, all.length);
    if (next === null) return;
    event.preventDefault();
    all[next]?.focus();
  };
  // The shell's guard sees the user go and shows sign in.
  const signOut = () => logout.mutate();
  return (
    <>
      <div
        ref={(element) => {
          menu = element;
        }}
        id={account_menu_id}
        popover="auto"
        role="menu"
        aria-label="Account menu"
        // The header is sticky and 72px tall, so a fixed spot lines the arrow up with the avatar.
        class="pmenu !fixed !top-[84px] bottom-auto left-auto m-0 overflow-visible p-0"
        onKeyDown={move}
        onToggle={(event) => event.newState === "open" && items()[0]?.focus()}
      >
        <Identity user={props.user} />
        <div class="pm-sep !mt-0" />
        <Item icon="profile" label="Profile" href={paths.profile()} onClick={close} />
        <Item icon="settings" label="Settings" href={paths.settings()} onClick={close} />
        <div class="pm-sep" />
        <Item
          icon="report"
          label="Report a problem"
          href={new_issue_url}
          external
          onClick={close}
        />
        <Item icon="rules" label="Game rules" />
        <Item icon="updates" label="Site updates" />
        <div class="pm-sep" />
        <button
          type="button"
          role="menuitem"
          class="pm-i danger mb-2 w-full cursor-pointer border-0"
          onClick={() => {
            close();
            // Signing out ends a guest for good, so it asks first.
            if (props.user.guest) setConfirming(true);
            else signOut();
          }}
        >
          <Icon name="sign-out" />
          Sign out
        </button>
      </div>
      <GuestSignOut open={confirming()} onClose={() => setConfirming(false)} onConfirm={signOut} />
    </>
  );
}

/** Outside the menu: a dialog inside a closed popover does not show. */
function GuestSignOut(props: { open: boolean; onClose: () => void; onConfirm: () => void }) {
  return (
    <Dialog open={props.open} onClose={() => props.onClose()} title="Sign out?">
      <p class="t1 mt-0">
        Signing out ends your guest session. Your lists and any unfinished game are lost.
      </p>
      <div class="flex justify-end gap-3">
        <Button size="small" onClick={() => props.onClose()}>
          Cancel
        </Button>
        <Button
          color="danger"
          size="small"
          onClick={() => {
            props.onClose();
            props.onConfirm();
          }}
        >
          Sign out
        </Button>
      </div>
    </Dialog>
  );
}

function Identity(props: { user: Me }) {
  return (
    <div class="relative flex items-center gap-3.5 overflow-hidden px-[18px] pt-[18px] pb-4">
      <HexPattern />
      <span class="relative flex drop-shadow-[0_0_8px_var(--glow)]">
        <Avatar name={props.user.username} />
      </span>
      <div class="relative flex min-w-0 flex-col gap-[3px] leading-tight">
        <span class="h2 truncate text-[15px]">{props.user.username}</span>
        <Show when={!props.user.guest} fallback={<span class="tl text-[13px]">Guest</span>}>
          <Standing user_id={props.user.id} />
        </Show>
        <Show when={connection() === "open"} fallback={<span class="td text-xs">Offline</span>}>
          <span class="st-ok flex items-center gap-1.5 text-xs">
            <span class="dot" />
            Online
          </span>
        </Show>
      </div>
    </div>
  );
}

function Standing(props: { user_id: number }) {
  const leaderboard = useLeaderboard();
  const line = () => {
    const ready = !leaderboard.isPending && !leaderboard.isLoadingError;
    const entry = ready ? leaderboard.data?.find((row) => row.user.id === props.user_id) : null;
    if (!entry) return "Unranked";
    return `Rank ${entry.rank} · ${entry.record.wins}W ${entry.record.losses}L`;
  };
  return <span class="tl text-[13px]">{line()}</span>;
}

/** Without an `href` the entry has no page yet and is disabled. */
function Item(props: {
  icon: IconName;
  label: string;
  href?: string;
  external?: boolean;
  onClick?: () => void;
}) {
  return (
    <Show
      when={props.href}
      fallback={
        <button
          type="button"
          role="menuitem"
          class="pm-i w-full border-0 bg-transparent opacity-45"
          disabled
        >
          <Icon name={props.icon} />
          {props.label}
        </button>
      }
    >
      <a
        href={props.href}
        role="menuitem"
        class="pm-i"
        target={props.external ? "_blank" : undefined}
        rel={props.external ? "noreferrer" : undefined}
        onClick={() => props.onClick?.()}
      >
        <Icon name={props.icon} />
        {props.label}
      </a>
    </Show>
  );
}
