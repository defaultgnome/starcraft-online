import { createSignal } from "solid-js";
import { useLogout } from "../../data/mutations";
import { paths } from "../../router";
import { GuestSignOut } from "../../shell/GuestSignOut";
import { Avatar } from "../../ui/Avatar";
import { Button } from "../../ui/Button";
import { Panel } from "../../ui/Panel";
import { guest_notice, guest_register_hint } from "./guest-text";

/** A guest's own `/profile`: there is no record to read. */
export function GuestProfile(props: { username: string }) {
  const logout = useLogout();
  const [confirming, setConfirming] = createSignal(false);
  return (
    <Panel class="flex flex-col items-start gap-4 px-4 py-5 md:px-7 md:py-6">
      <div class="flex min-w-0 items-center gap-4">
        <Avatar name={props.username} size="hero" />
        <h1 class="h1 text-[22px] break-words md:text-[32px]">{props.username}</h1>
      </div>
      <p class="t1 m-0">{guest_notice}</p>
      <p class="tl m-0 text-sm">{guest_register_hint}</p>
      <div class="flex flex-wrap gap-3">
        <Button size="small" href={paths.settings()}>
          Settings
        </Button>
        {/* Phones have no account menu, so sign out is here. */}
        <Button color="danger" size="small" onClick={() => setConfirming(true)}>
          Sign out
        </Button>
      </div>
      <GuestSignOut
        open={confirming()}
        onClose={() => setConfirming(false)}
        onConfirm={() => logout.mutate()}
      />
    </Panel>
  );
}
