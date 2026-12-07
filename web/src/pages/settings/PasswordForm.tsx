import { createSignal, Show } from "solid-js";
import { ApiError } from "../../data/errors";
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
  // An error that names no field goes under the new password.
  const errorFor = (field: "current_password" | "new_password") => {
    const error = change.error;
    if (!error) return undefined;
    const named = error instanceof ApiError ? error.field : null;
    return (named ?? "new_password") === field ? error.message : undefined;
  };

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
          value={current()}
          onInput={setCurrent}
          error={errorFor("current_password")}
        />
      </Show>
      <TextField
        label="New password"
        type="password"
        autocomplete="new-password"
        value={next()}
        onInput={setNext}
        error={errorFor("new_password")}
      />
      <div class="flex gap-3">
        <Button small type="submit" disabled={incomplete() || change.isPending}>
          Save password
        </Button>
        <Button small onClick={() => props.onDone()}>
          Cancel
        </Button>
      </div>
    </form>
  );
}
