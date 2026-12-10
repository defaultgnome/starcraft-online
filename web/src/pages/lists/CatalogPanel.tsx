import type { JSX } from "@solidjs/web";
import { createSignal } from "solid-js";
import { Panel } from "../../ui/Panel";
import { TextField } from "../../ui/TextField";

/** A step's cards under a search box; `children` is given what was typed. */
export function CatalogPanel(props: {
  title: string;
  children: (search: () => string) => JSX.Element;
}) {
  const [search, setSearch] = createSignal("");
  return (
    <Panel
      head={
        <>
          <h2 class="h2 text-lg">{props.title}</h2>
          <div class="w-full md:w-60">
            <TextField
              label={`Search ${props.title}`}
              hideLabel
              type="search"
              icon="search"
              placeholder="Search"
              autocomplete="off"
              value={search()}
              onInput={setSearch}
            />
          </div>
        </>
      }
    >
      <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">{props.children(search)}</div>
    </Panel>
  );
}

export function SectionHead(props: { title: string; note?: string }) {
  return (
    <div class="flex items-baseline justify-between gap-3 pt-2">
      <h3 class="cap t1">{props.title}</h3>
      <span class="cap tl">{props.note}</span>
    </div>
  );
}
