import { createEffect, createSignal, Show } from "solid-js";
import { IconButton } from "../../ui/IconButton";
import { fitName, nameFits } from "./table-view";

export function TableName(props: {
  name: string;
  editable: boolean;
  onRename: (name: string) => void;
}) {
  const [editing, setEditing] = createSignal(false);
  let rename: HTMLElement | undefined;
  let refocus = false;
  // The rename button is gone while editing; hand focus back when a key ends the edit.
  createEffect(editing, (now) => {
    if (!now && refocus) rename?.focus();
    refocus = false;
  });
  // The server bounds a name in UTF-8 bytes, which `maxlength` (UTF-16 units) cannot count, so
  // an input that overshoots is cut to the longest prefix that fits.
  const commit = (text: string) => {
    if (!editing()) return;
    setEditing(false);
    const name = fitName(text.trim()).trim();
    if (name && name !== props.name) props.onRename(name);
  };
  return (
    <div class="flex min-w-0 items-center gap-3">
      <Show
        when={editing()}
        fallback={<h1 class="h1 min-w-0 text-2xl break-words md:text-[30px]">{props.name}</h1>}
      >
        <div class="inp min-w-0 !h-11">
          <input
            aria-label="Table name"
            autocomplete="off"
            enterkeyhint="done"
            ref={(input) => queueMicrotask(() => input.select())}
            value={props.name}
            onInput={(event) => {
              // An IME's composition is left alone; `commit` cuts what it leaves too long.
              if (event.isComposing) return;
              const input = event.currentTarget;
              if (!nameFits(input.value)) input.value = fitName(input.value);
            }}
            onBlur={(event) => commit(event.currentTarget.value)}
            onKeyDown={(event) => {
              if (event.key === "Enter") {
                refocus = true;
                commit(event.currentTarget.value);
              }
              if (event.key === "Escape") {
                refocus = true;
                setEditing(false);
              }
            }}
          />
        </div>
      </Show>
      <Show when={props.editable && !editing()}>
        <IconButton
          icon="pencil"
          label="Rename table"
          size={14}
          ref={(element) => {
            rename = element;
          }}
          onClick={() => setEditing(true)}
        />
      </Show>
    </div>
  );
}
