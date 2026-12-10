import { nameOf } from "../../data/ids";
import { createMemo, createSignal, Show } from "solid-js";
import { useContentData } from "../../data/content";
import { useEngine } from "../../engine/use-engine";
import type { ArmyList } from "../../gen/api";
import { paths } from "../../router";
import { Button } from "../../ui/Button";
import { FactionMark } from "../../ui/FactionMark";
import { counted, FACTION_NAMES, formatMinerals, limitsLabel } from "../../ui/values";
import { knownIssues } from "./list-issues";
import { inputOf, listCheck, listTotals } from "./list-math";

/** A saved list on the Lists page: what it spends, and how many issues the editor would show. */
export function ListRow(props: { list: ArmyList; onDelete: (list: ArmyList) => void }) {
  const content = useContentData();
  const { engine, error: engine_error } = useEngine();
  // An unplayable list may name content the engine no longer has.
  const sums = createMemo(() => {
    const data = content.data;
    const loaded = engine();
    if (!data || !loaded || !props.list.playable) return null;
    const draft = inputOf(props.list);
    const totals = listTotals(loaded, draft, data.rules_version);
    const checked = listCheck(loaded, draft, data.rules_version);
    const issues = knownIssues(draft, checked, data)?.length;
    return { totals, issues, failure: checked.failure };
  });
  const failure = () => engine_error() ?? sums()?.failure;
  const card = () =>
    nameOf(content.data?.faction_cards ?? [], props.list.faction_card) ?? "No faction card";
  const spent = () => {
    const totals = sums()?.totals;
    const minerals = formatMinerals(totals?.minerals_spent ?? props.list.minerals);
    return `${minerals} · ${totals?.gas_spent ?? "—"} gas · ${totals?.supply ?? "—"} Supply`;
  };
  return (
    <div class="fr row flex-wrap !gap-y-3 py-3">
      <span class="flex-none">
        <FactionMark faction={props.list.faction} size={36} />
      </span>
      <div class="flex min-w-0 flex-1 flex-col leading-tight">
        <a class="rt truncate text-base no-underline" href={paths.lists(String(props.list.id))()}>
          {props.list.name}
        </a>
        <span class="tl text-[13px]">
          {FACTION_NAMES[props.list.faction]} · {card()} · {limitsLabel(props.list.limits)}
        </span>
      </div>
      <div class="flex items-center gap-3 text-sm max-md:basis-full">
        <Show
          when={props.list.playable}
          fallback={<span class="td">Unplayable: its content changed. Rebuild it.</span>}
        >
          <span class="num">{spent()}</span>
          <Show when={sums()?.issues}>{(issues) => <IssueMark count={issues()} />}</Show>
          <Show when={failure()}>{(text) => <span class="text-bad">{text()}</span>}</Show>
        </Show>
      </div>
      <div class="flex gap-2.5 max-md:basis-full">
        <Button size="small" class="max-md:flex-1" href={paths.lists(String(props.list.id))()}>
          Edit<span class="sr-only"> {props.list.name}</span>
        </Button>
        <Button size="small" class="max-md:flex-1" onClick={() => props.onDelete(props.list)}>
          Delete<span class="sr-only"> {props.list.name}</span>
        </Button>
      </div>
    </div>
  );
}

/** A red "!" saying how many issues, on hover and on tap. */
function IssueMark(props: { count: number }) {
  const [open, setOpen] = createSignal(false);
  const text = () => counted(props.count, "issue");
  return (
    <span class="group relative flex">
      <button
        type="button"
        class={[
          "border-bad text-bad relative flex size-6 items-center justify-center",
          "rounded-full border font-bold before:absolute before:-inset-2.5",
        ]}
        aria-label={text()}
        aria-expanded={open() ? "true" : "false"}
        onClick={() => setOpen((shown) => !shown)}
        onBlur={() => setOpen(false)}
      >
        !
      </button>
      <span
        class={[
          "menu absolute right-0 bottom-full z-10 mb-1 px-3 whitespace-nowrap",
          open() ? "block" : "hidden group-hover:block",
        ]}
        aria-hidden="true"
      >
        {text()}
      </span>
    </span>
  );
}
