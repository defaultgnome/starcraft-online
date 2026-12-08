import { createSignal, Show } from "solid-js";
import { useUpdateMe } from "../../data/mutations";
import { settings } from "../../data/settings";
import type { Me } from "../../gen/api";
import { Avatar } from "../../ui/Avatar";
import { Button } from "../../ui/Button";
import { TextField } from "../../ui/TextField";

/** Avatar and name; the pencil swaps the name for a field. */
export function Identity(props: { me: Me }) {
  const [draft, setDraft] = createSignal<string | null>(null);
  const update = useUpdateMe();

  function save(event: SubmitEvent): void {
    event.preventDefault();
    const username = draft()?.trim();
    if (!username || username === props.me.username) {
      setDraft(null);
      return;
    }
    const body = { username, icon_id: props.me.icon_id, settings: settings() };
    // A failure toasts by itself and leaves the field open.
    update.mutate(body).then(
      () => setDraft(null),
      () => {},
    );
  }

  return (
    <div class="srow max-md:!flex-col max-md:!gap-4">
      <Avatar name={props.me.username} size="large" />
      <Show
        when={draft() !== null}
        fallback={
          <div class="flex min-w-0 flex-1 items-center justify-center gap-3 md:justify-start">
            <span class="h1 min-w-0 text-center !text-[22px] break-words md:!text-[26px]">
              {props.me.username}
            </span>
            <button
              type="button"
              class="fr ib flex-none max-md:!size-11"
              aria-label="Edit name"
              onClick={() => setDraft(props.me.username)}
            >
              <svg
                width="16"
                height="16"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                aria-hidden="true"
              >
                <path d="M4 20l1-5L16 4l4 4L9 19z" />
              </svg>
            </button>
          </div>
        }
      >
        <form class="flex flex-1 flex-wrap items-center gap-3 self-stretch" onSubmit={save}>
          <div class="min-w-[200px] flex-1">
            <TextField
              label="Name"
              hideLabel
              autocomplete="username"
              value={draft() ?? ""}
              onInput={setDraft}
            />
          </div>
          <Button size="small" type="submit" disabled={update.isPending}>
            Save
          </Button>
          <Button size="small" onClick={() => setDraft(null)}>
            Cancel
          </Button>
        </form>
      </Show>
      {/* Disabled: there are no pictures to choose from. */}
      <Button size="small" class="!h-11 flex-none max-md:self-stretch md:!h-10" disabled>
        Change picture
      </Button>
    </div>
  );
}
