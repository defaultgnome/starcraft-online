import { createSignal, Show } from "solid-js";
import { IconButton } from "../../ui/IconButton";
import { nameFits } from "./table-view";

export function TableName(props: {
  name: string;
  editable: boolean;
  onRename: (name: string) => void;
}) {
  const [editing, setEditing] = createSignal(false);
  // The server bounds a name in UTF-8 bytes, which `maxlength` (UTF-16 units) cannot count, so
  // typing that would pass the bound is undone.
  let accepted = "";
  const commit = (text: string) => {
    if (!editing()) return;
    setEditing(false);
    const name = text.trim();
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
            ref={(input) => {
              accepted = props.name;
              queueMicrotask(() => input.select());
            }}
            value={props.name}
            onInput={(event) => {
              const input = event.currentTarget;
              if (nameFits(input.value)) accepted = input.value;
              else input.value = accepted;
            }}
            onBlur={(event) => commit(event.currentTarget.value)}
            onKeyDown={(event) => {
              if (event.key === "Enter") commit(event.currentTarget.value);
              if (event.key === "Escape") setEditing(false);
            }}
          />
        </div>
      </Show>
      <Show when={props.editable && !editing()}>
        <IconButton icon="pencil" label="Rename table" size={14} onClick={() => setEditing(true)} />
      </Show>
    </div>
  );
}
