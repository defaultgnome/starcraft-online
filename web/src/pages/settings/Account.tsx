import { useLocation } from "@solidjs/router";
import { createSignal, Show } from "solid-js";
import { useUnlinkDiscord } from "../../data/mutations";
import type { Me } from "../../gen/api";
import { Button } from "../../ui/Button";
import { Icon } from "../../ui/Icon";
import { linkFailure } from "../auth/auth-errors";
import { FormError } from "../auth/parts";
import { DeleteAccount } from "./DeleteAccount";
import { Identity } from "./Identity";
import { PasswordForm } from "./PasswordForm";
import { Row } from "./rows";

const action_class = "!h-11 w-[104px] flex-none md:!h-10 md:w-[130px]";

export default function Account(props: { me: Me }) {
  const [changing_password, setChangingPassword] = createSignal(false);
  const [deleting, setDeleting] = createSignal(false);
  const location = useLocation();
  return (
    <>
      <Identity me={props.me} />
      <Row
        title="Password"
        description={
          props.me.has_password
            ? "Changing it signs out your other devices."
            : "You sign in with Discord. “Forgot password” sets one."
        }
      >
        <Button
          small
          class={action_class}
          disabled={!props.me.has_password}
          onClick={() => setChangingPassword((open) => !open)}
        >
          Change
        </Button>
      </Row>
      <Show when={changing_password()}>
        <PasswordForm onDone={() => setChangingPassword(false)} />
      </Show>
      <Row
        title="Discord"
        description="When linked, you can sign in with Discord or your password."
      >
        <DiscordButton me={props.me} />
      </Row>
      <FormError message={linkFailure(location.search)} />
      <Row
        title="Delete account"
        titleClass="p2 !text-[var(--tl)]"
        description={
          "Removes your account for good. " + "Other players keep their match history with you."
        }
      >
        <Button small danger class={action_class} onClick={() => setDeleting((open) => !open)}>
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
        <a
          class={["btn sm gap-2", action_class]}
          href="/api/auth/discord/start?intent=link"
          target="_self"
        >
          <Icon name="discord" size={16} />
          Link
        </a>
      }
    >
      {/* Without a password, unlinking would lock the account out. */}
      <Button
        small
        class={action_class}
        disabled={!props.me.has_password || unlink.isPending}
        onClick={() => unlink.mutate()}
      >
        Unlink
      </Button>
    </Show>
  );
}
