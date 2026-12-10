import { createSignal, For } from "solid-js";
import { Async } from "../data/Async";
import { reported, useDeleteList } from "../data/mutations";
import { useLists } from "../data/queries";
import type { ArmyList } from "../gen/api";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";
import { Panel } from "../ui/Panel";
import { EmptyState } from "../ui/states";
import { toast } from "../ui/toast";
import { ListRow } from "./lists/ListRow";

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
              Lists <span class="tl text-sm">{lists.data ? `· ${lists.data.length}` : ""}</span>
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
              <For each={data()}>{(list) => <ListRow list={list} onDelete={setDoomed} />}</For>
            )}
          </Async>
        </div>
      </Panel>

      <Dialog open={doomed() !== null} onClose={() => setDoomed(null)} title="Delete list">
        <p class="t1 mb-6">Delete {doomed()?.name}? This cannot be undone.</p>
        <div class="flex justify-end gap-3">
          <Button size="small" autofocus onClick={() => setDoomed(null)}>
            Cancel
          </Button>
          <Button color="danger" size="small" onClick={confirmDelete}>
            Delete
          </Button>
        </div>
      </Dialog>
    </main>
  );
}
