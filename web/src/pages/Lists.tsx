import { createSignal, For, Show } from "solid-js";
import { Async } from "../data/Async";
import { useDeleteList } from "../data/mutations";
import { useLists } from "../data/queries";
import type { ArmyList } from "../gen/api";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";
import { FactionMark } from "../ui/FactionMark";
import { Panel } from "../ui/Panel";
import { EmptyState } from "../ui/states";
import { toast } from "../ui/toast";
import { FACTION_NAMES, formatMinerals, limitsLabel } from "../ui/values";

// The query client already toasts a failed write.
const reported = () => {};

export default function Lists() {
  useTitle("Lists");
  const lists = useLists();
  const remove = useDeleteList();
  const [doomed, setDoomed] = createSignal<ArmyList | null>(null);
  const confirmDelete = () => {
    const list = doomed();
    if (!list) return;
    remove.mutate(list.id).then(() => toast(`Deleted ${list.name}`), reported);
    setDoomed(null);
  };
  const newList = () => (
    <Button color="secondary" size="small" href={paths.lists("new")()}>
      New list
    </Button>
  );

  return (
    <main class="mx-auto w-full max-w-[1320px] flex-1 p-4 md:p-8">
      <Panel
        head={
          <>
            <h1 class="h2 text-lg">
              Lists <span class="tl text-sm">· {lists.data?.length ?? 0}</span>
            </h1>
            {newList()}
          </>
        }
      >
        <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">
          <Async
            query={lists}
            empty={(data) => data.length === 0}
            emptyView={
              <EmptyState
                title="No lists yet"
                body="Build an army list to take to a table."
                action={newList()}
              />
            }
          >
            {(data) => (
              <For each={data()}>{(list) => <Row list={list} onDelete={setDoomed} />}</For>
            )}
          </Async>
        </div>
      </Panel>

      <Dialog open={doomed() !== null} onClose={() => setDoomed(null)} title="Delete list">
        <p class="t1 mb-6">Delete {doomed()?.name}? This cannot be undone.</p>
        <div class="flex justify-end gap-3">
          <Button size="small" onClick={() => setDoomed(null)}>
            Keep it
          </Button>
          <Button color="danger" size="small" onClick={confirmDelete}>
            Delete
          </Button>
        </div>
      </Dialog>
    </main>
  );
}

function Row(props: { list: ArmyList; onDelete: (list: ArmyList) => void }) {
  const count = () => props.list.units.length;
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
          {FACTION_NAMES[props.list.faction]} · {limitsLabel(props.list.limits)}
        </span>
      </div>
      <div class="flex gap-4 text-sm max-md:basis-full md:w-60">
        <Show
          when={props.list.playable}
          fallback={<span class="td">Unplayable: its content changed. Rebuild it.</span>}
        >
          <span class="num md:w-32">{formatMinerals(props.list.minerals)}</span>
          <span class="t1">
            {count()} {count() === 1 ? "Unit" : "Units"}
          </span>
        </Show>
      </div>
      <div class="flex gap-2.5 max-md:basis-full">
        <Button size="small" class="max-md:flex-1" href={paths.lists(String(props.list.id))()}>
          Edit
        </Button>
        <Button size="small" class="max-md:flex-1" onClick={() => props.onDelete(props.list)}>
          Delete
        </Button>
      </div>
    </div>
  );
}
