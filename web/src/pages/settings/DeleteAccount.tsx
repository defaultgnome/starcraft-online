import { createSignal } from "solid-js";
import { useDeleteMe } from "../../data/mutations";
import { isPhone } from "../../media";
import { Button } from "../../ui/Button";
import { Icon } from "../../ui/Icon";

/** The inline confirm. Once the account is gone the shell's guard goes to sign-in. */
export function DeleteAccount(props: { username: string; onCancel: () => void }) {
  const [typed, setTyped] = createSignal("");
  const remove = useDeleteMe();
  const confirmed = () => typed() === props.username;

  function submit(event: SubmitEvent): void {
    event.preventDefault();
    if (confirmed() && !remove.isPending) remove.mutate({ confirm_username: typed() });
  }

  return (
    <form class="dz p2 flex flex-col gap-3.5 px-4 py-4 md:px-5" onSubmit={submit}>
      <div class="tl flex items-center gap-3">
        <Icon name="report" size={22} />
        <h3 class="h2 !text-base">Are you sure?</h3>
      </div>
      <p class="t1 text-sm">
        This can't be undone. Type {isPhone() ? "" : "your callsign "}
        <strong class="t0">{props.username}</strong> to confirm.
      </p>
      <div class="flex flex-wrap gap-3">
        <label class="inp min-w-[220px] flex-1 max-md:!h-11 max-md:basis-full">
          <input
            type="text"
            aria-label="Type your callsign to confirm"
            placeholder={props.username}
            autocomplete="off"
            autocapitalize="off"
            spellcheck={false}
            ref={(el) => queueMicrotask(() => el.focus())}
            autofocus
            value={typed()}
            onInput={(event) => setTyped(event.currentTarget.value)}
          />
        </label>
        <Button size="small" class="max-md:flex-1" onClick={() => props.onCancel()}>
          Cancel
        </Button>
        <Button
          color="danger"
          size="small"
          type="submit"
          class="max-md:flex-1"
          disabled={!confirmed() || remove.isPending}
        >
          {remove.isPending ? "Deleting…" : "Delete forever"}
        </Button>
      </div>
    </form>
  );
}
