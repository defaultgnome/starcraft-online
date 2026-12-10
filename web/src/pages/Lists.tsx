import { createSignal, For } from "solid-js";
import { Async } from "../data/Async";
import { reported, useDeleteList } from "../data/mutations";
import { useLists } from "../data/queries";
import type { ArmyList } from "../gen/api";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { ConfirmDialog } from "../ui/ConfirmDialog";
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

      <ConfirmDialog
        open={doomed() !== null}
        title="Delete list"
        body={`Delete ${doomed()?.name}? This cannot be undone.`}
        action="Delete"
        onCancel={() => setDoomed(null)}
        onConfirm={confirmDelete}
      />
    </main>
  );
}
