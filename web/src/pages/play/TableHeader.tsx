import { Show } from "solid-js";
import type { Table, TableCreate } from "../../gen/api";
import { paths } from "../../router";
import { Button } from "../../ui/Button";
import { Toggle } from "../../ui/Toggle";
import { copyInvite } from "./invite";
import { TableName } from "./TableName";
import { inviteLink } from "./table-view";
import type { TableChange } from "./table-writer";

export function TableHeader(props: {
  table: Table | null;
  options: TableCreate;
  hosting: boolean;
  onChange: (change: TableChange) => void;
}) {
  const players = () => (props.table ? props.table.seats.filter(Boolean).length : 1);
  const link = () => {
    const table = props.table;
    if (!table?.invite_code) return null;
    return inviteLink(location.origin, paths.play(), table.id, table.invite_code);
  };
  return (
    // From lg the table shares the panel with the match settings, too narrow for one row.
    <div
      class={[
        "flex flex-col gap-4",
        "md:max-lg:flex-row md:max-lg:items-start md:max-lg:justify-between",
      ]}
    >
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
          "border-e1 flex flex-col gap-2 border px-3.5 py-3",
          "md:max-lg:items-end md:max-lg:border-0 md:max-lg:p-0",
        ]}
      >
        <div class="flex items-center justify-between gap-3">
          <span class="cap t1">{props.options.settings.private ? "Private" : "Public"}</span>
          <Toggle
            label="Private table"
            checked={props.options.settings.private}
            disabled={!props.hosting}
            onChange={(value) => props.onChange({ settings: { private: value } })}
          />
        </div>
        <Show when={props.options.settings.private}>
          <span class="tl text-[13px]">Invite only</span>
          <Show when={link()}>
            {(url) => (
              <>
                <span class="num max-w-[260px] text-[13px] break-all select-all">{url()}</span>
                <Button size="small" onClick={() => copyInvite(props.table)}>
                  Copy invite link
                </Button>
              </>
            )}
          </Show>
        </Show>
      </div>
    </div>
  );
}
