import { createSignal, Show } from "solid-js";
import { fieldError, formError } from "../../data/errors";
import { useChangePassword } from "../../data/mutations";
import { Button } from "../../ui/Button";
import { TextField } from "../../ui/TextField";
import { toast } from "../../ui/toast";

/** Without a password yet (a Discord account), this sets one: there is no current one. */
export function PasswordForm(props: { hasPassword: boolean; onDone: () => void }) {
  const [current, setCurrent] = createSignal("");
  const [next, setNext] = createSignal("");
  const change = useChangePassword();
  const incomplete = () => (props.hasPassword && !current()) || !next();
  function submit(event: SubmitEvent): void {
    event.preventDefault();
    if (incomplete() || change.isPending) return;
    // A failure shows under its field, from `change.error`.
    change.mutate({ current_password: current(), new_password: next() }).then(
      () => {
        toast(props.hasPassword ? "Password changed." : "Password set.", "ok");
        props.onDone();
      },
      () => {},
    );
  }

  return (
    <form class="flex flex-col gap-4 py-4 md:max-w-[420px]" onSubmit={submit}>
      <Show when={props.hasPassword}>
        <TextField
          label="Current password"
          type="password"
          autocomplete="current-password"
          autofocus
          value={current()}
          onInput={setCurrent}
          error={fieldError(change.error, "current_password")}
        />
      </Show>
      <TextField
        label="New password"
        type="password"
        autocomplete="new-password"
        autofocus={!props.hasPassword}
        value={next()}
        onInput={setNext}
        // An error that names no field goes here too.
        error={formError(change.error, ["current_password"]) ?? undefined}
      />
      <div class="flex gap-3">
        <Button size="small" type="submit" disabled={incomplete() || change.isPending}>
          {change.isPending ? "Saving…" : "Save password"}
        </Button>
        <Button size="small" onClick={() => props.onDone()}>
          Cancel
        </Button>
      </div>
    </form>
  );
}
