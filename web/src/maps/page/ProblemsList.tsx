// Every engine load-check problem in the open map; a row selects the piece it names.
import { For, Show } from "solid-js";
import { Panel } from "../../ui/Panel";
import type { EditorPage } from "./page-state";

export function ProblemsList(props: { page: EditorPage }) {
  const page = props.page;
  return (
    <Panel head={<h2 class="h2">Problems ({page.problems().length})</h2>}>
      <ul class="flex max-h-40 flex-col gap-1 overflow-y-auto p-3 text-[13px]">
        <Show when={page.problems().length === 0}>
          <li class="t1">None: the engine would load this map.</li>
        </Show>
        <For each={page.problems()}>
          {(problem) => (
            <li>
              <button
                type="button"
                class="text-bad cursor-pointer text-left"
                disabled={problem.piece === null}
                onClick={() => problem.piece !== null && page.setSelection([problem.piece])}
              >
                {problem.code}: {problem.message}
              </button>
            </li>
          )}
        </For>
      </ul>
    </Panel>
  );
}
