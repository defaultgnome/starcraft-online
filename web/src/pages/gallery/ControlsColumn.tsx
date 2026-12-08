import { For } from "solid-js";
import { Button } from "../../ui/Button";
import { Icon } from "../../ui/Icon";
import { IconButton } from "../../ui/IconButton";
import { TextField } from "../../ui/TextField";

const TABLES = [
  { state: "", resources: "1K", name: "Orin's Table", terms: "Casual · No limit" },
  { state: "is-hover", resources: "2K", name: "Deckard's Table", terms: "Ranked · Short" },
  { state: "is-sel", resources: "2K", name: "Vega's Table", terms: "Ranked · Long" },
];

const SEARCHES = [
  { label: "Search, disabled", class: "", value: "", disabled: true },
  { label: "Search", class: "", value: "", disabled: false },
  { label: "Search, hover", class: "is-hover", value: "", disabled: false },
  { label: "Search, focused", class: "is-focus", value: "This is what players type" },
];

const CALL_STATES = ["", "is-hover", "is-sel", "is-off"];

export function TableRows() {
  return (
    <div class="flex flex-col gap-3">
      <div class="cap t1 !text-[13px]">Table rows</div>
      <div class="track mt-2 mb-1.5">
        <b class="w-[62%]" />
        <i class="left-[6%]" />
        <i class="left-[61%]" />
        <i class="left-[92%]" />
      </div>
      <For each={TABLES}>
        {(table) => (
          <div class={["fr row", table.state]}>
            <span class="idx">{table.resources}</span>
            <span class="rt">{table.name}</span>
            <span class="tl text-sm max-md:hidden">+ {table.terms}</span>
            <span class="st-ok ml-auto text-sm">Looking for 1 more</span>
            <span class="num w-[34px] text-right text-sm">1/2</span>
          </div>
        )}
      </For>
    </div>
  );
}

export function Inputs() {
  return (
    <div class="flex flex-col gap-3">
      <div class="cap t1 !text-[13px]">Inputs</div>
      <div class="flex flex-wrap items-start gap-5.5">
        <div class="flex flex-1 basis-60 flex-col gap-2.5">
          <For each={SEARCHES}>
            {(search) => (
              <TextField
                hideLabel
                type="search"
                icon="search"
                placeholder="Search tables"
                label={search.label}
                value={search.value}
                class={search.class}
                disabled={search.disabled}
                onInput={() => {}}
              />
            )}
          </For>
        </div>
        <Picker />
      </div>
    </div>
  );
}

export function Calls() {
  return (
    <div class="flex flex-col gap-3">
      <div class="cap t1 !text-[13px]">Calls to action</div>
      <div class="grid grid-cols-1 gap-x-6 gap-y-6.5 pt-1 md:grid-cols-2">
        <For each={CALL_STATES}>
          {(state) => (
            <>
              <Button variant="cta" color="secondary" class={state} disabled={state === "is-off"}>
                Play ranked
              </Button>
              <Button variant="cta" class={state} disabled={state === "is-off"}>
                Play casual
              </Button>
            </>
          )}
        </For>
      </div>
    </div>
  );
}

function Picker() {
  return (
    <div class="flex flex-col gap-2.5">
      <div class="flex gap-2.5">
        <IconButton icon="search" label="Search" />
        <IconButton icon="close" label="Clear" class="is-hover" />
        <IconButton icon="filter" label="Filter" class="is-sel" />
      </div>
      <div class="inp is-focus w-[170px] justify-between">
        <span class="t0 text-[15px]">Newest</span>
        <Icon name="chevron-down" size={14} />
      </div>
      <div class="menu -mt-[9px] w-[170px]">
        <div>Newest</div>
        <div class="on">Most played</div>
        <div>Resources</div>
        <div>Friends first</div>
      </div>
      <div class="flex items-center gap-2.5">
        <span class="chk" />
        <span class="chk">
          <Icon name="check" size={12} />
        </span>
        <span class="tl text-sm">Ranked only</span>
      </div>
    </div>
  );
}
