import { useParams } from "@solidjs/router";
import { Show } from "solid-js";
import { useContentData } from "../data/content";
import { Async } from "../data/Async";
import { useLists } from "../data/queries";
import { paths } from "../router";
import { useTitle } from "../shell/title";
import { Button } from "../ui/Button";
import { EmptyState } from "../ui/states";
import { Editor } from "./lists/Editor";

export default function ListEditor() {
  const params = useParams<{ id: string }>();
  const lists = useLists();
  const content = useContentData();
  const is_new = () => params.id === "new";
  const found = () => lists.data?.find((list) => String(list.id) === params.id);
  useTitle(() => (is_new() ? "New list" : `Edit ${found()?.name ?? "list"}`));

  return (
    <main class="mx-auto flex w-full max-w-[1320px] flex-1 flex-col gap-6 p-4 md:p-8">
      <Async query={lists}>
        {() => (
          <Async query={content}>
            {(data) => (
              // Not keyed: a refetch of the lists must not lose the draft in the editor.
              <Show
                when={is_new() || found()}
                fallback={
                  <EmptyState
                    title="No such list"
                    action={
                      <Button variant="cta" href={paths.lists()}>
                        Back to lists
                      </Button>
                    }
                  />
                }
              >
                <Editor list={found()} lists={lists.data ?? []} content={data()} />
              </Show>
            )}
          </Async>
        )}
      </Async>
    </main>
  );
}
