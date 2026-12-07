import { Show } from "solid-js";
import type { Table, TableCreate } from "../../gen/api";
import { Toggle } from "../../ui/Toggle";
import { TableName } from "./TableName";
import type { TableChange } from "./table-writer";

export function TableHeader(props: {
  table: Table | null;
  options: TableCreate;
  hosting: boolean;
  onChange: (change: TableChange) => void;
}) {
  const players = () => (props.table ? props.table.seats.filter(Boolean).length : 1);
  return (
    <div class="flex flex-col gap-4 md:flex-row md:items-start md:justify-between">
      <div class="flex min-w-0 flex-col gap-1.5">
        <TableName
          name={props.options.name}
          editable={props.hosting}
          onRename={(name) => props.onChange({ name })}
        />
        <div class="tl">
          Players <span class="num">{players()}</span> of 2
        </div>
      </div>
      <div
        class={[
          "max-md:border-e1 flex flex-col gap-2 max-md:border max-md:px-3.5 max-md:py-3",
          "md:items-end",
        ]}
      >
        <div class="flex items-center justify-between gap-3">
          <span class="cap t1">Private</span>
          <Toggle
            label="Private table"
            checked={props.options.settings.private}
            disabled={!props.hosting}
            onChange={(value) => props.onChange({ settings: { private: value } })}
          />
        </div>
        <Show when={props.options.settings.private}>
          <span class="tl text-[13px]">
            Invite only
            <Show when={props.table?.invite_code}>
              {(code) => (
                <>
                  {" · code "}
                  <span class="num tracking-widest select-all">{code()}</span>
                </>
              )}
            </Show>
          </span>
        </Show>
      </div>
    </div>
  );
}
