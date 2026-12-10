import { useLocation, useNavigate } from "@solidjs/router";
import { createEffect, createSignal, Show } from "solid-js";
import { useUnlinkDiscord } from "../../data/mutations";
import type { Me } from "../../gen/api";
import { Button } from "../../ui/Button";
import { Icon } from "../../ui/Icon";
import { toast } from "../../ui/toast";
import { linkNotice } from "../auth/auth-errors";
import { guest_notice, guest_register_hint } from "../profile/guest-text";
import { DeleteAccount } from "./DeleteAccount";
import { Identity } from "./Identity";
import { PasswordForm } from "./PasswordForm";
import { Label, Row } from "./rows";

const action_class = "!h-11 w-[104px] flex-none md:!h-10 md:w-[130px]";

export default function Account(props: { me: Me }) {
  return (
    <Show when={!props.me.guest} fallback={<GuestAccount />}>
      <RegisteredAccount me={props.me} />
    </Show>
  );
}

/** A guest has no name to change, password, Discord link or account to delete. */
function GuestAccount() {
  return (
    <div class="srow last:!bg-none">
      <Label title={guest_notice} description={guest_register_hint} />
    </div>
  );
}

function RegisteredAccount(props: { me: Me }) {
  const [changing_password, setChangingPassword] = createSignal(false);
  const [deleting, setDeleting] = createSignal(false);
  const location = useLocation();
  const navigate = useNavigate();
  // What the Discord round trip came back with: said once, then out of the address bar.
  createEffect(
    () => location.search,
    (search) => {
      const notice = linkNotice(search);
      if (!notice) return;
      toast(notice.message, notice.kind);
      navigate(location.pathname, { replace: true });
    },
  );
  return (
    <>
      <Identity me={props.me} />
      <Row
        title="Password"
        description={
          props.me.has_password
            ? "Changing it signs out your other devices."
            : "You sign in with Discord. Set one to sign in without it."
        }
      >
        <Button
          size="small"
          class={action_class}
          aria-expanded={changing_password() ? "true" : "false"}
          onClick={() => setChangingPassword((open) => !open)}
        >
          Change
        </Button>
      </Row>
      <Show when={changing_password()}>
        <PasswordForm
          hasPassword={props.me.has_password}
          onDone={() => setChangingPassword(false)}
        />
      </Show>
      <Row
        title="Discord"
        description="When linked, you can sign in with Discord or your password."
      >
        <DiscordButton me={props.me} />
      </Row>
      <Row
        title="Delete account"
        titleClass="p2 !text-[var(--tl)]"
        description={
          "Removes your account for good. " + "Other players keep their match history with you."
        }
      >
        <Button
          color="danger"
          size="small"
          class={action_class}
          aria-expanded={deleting() ? "true" : "false"}
          onClick={() => setDeleting((open) => !open)}
        >
          Delete
        </Button>
      </Row>
      <Show when={deleting()}>
        <DeleteAccount username={props.me.username} onCancel={() => setDeleting(false)} />
      </Show>
    </>
  );
}

function DiscordButton(props: { me: Me }) {
  const unlink = useUnlinkDiscord();
  return (
    <Show
      when={props.me.discord_linked}
      fallback={
        // `target` makes it a full page load: the server redirects to Discord.
        <Button
          size="small"
          class={["gap-2", action_class]}
          href="/api/auth/discord/start?intent=link"
          target="_self"
        >
          <Icon name="discord" size={16} />
          Link
        </Button>
      }
    >
      {/* Without a password, unlinking would lock the account out. */}
      <Button
        size="small"
        class={action_class}
        title={props.me.has_password ? undefined : "Set a password first"}
        disabled={!props.me.has_password || unlink.isPending}
        onClick={() => unlink.mutate()}
      >
        {unlink.isPending ? "Unlinking…" : "Unlink"}
      </Button>
    </Show>
  );
}
