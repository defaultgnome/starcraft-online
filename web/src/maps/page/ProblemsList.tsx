// The editor checks (the engine's load check and the editor's own); a row selects its piece.
import { For, Show } from "solid-js";
import { Panel } from "../../ui/Panel";
import type { EditorPage } from "./page-state";

export function ProblemsList(props: { page: EditorPage }) {
  const page = props.page;
  return (
    <Panel head={<h2 class="h2">Editor checks ({page.problems().length})</h2>}>
      <p class="t1 px-3 pt-3 text-[13px]">
        Quick checks made while you edit. The engine load check in the preview panel is the
        authority.
      </p>
      <ul class="flex max-h-40 flex-col gap-1 overflow-y-auto p-3 text-[13px]">
        <Show when={page.problems().length === 0}>
          <li class="t1">No editor checks failed.</li>
        </Show>
        <For each={page.problems()}>
          {(problem) => (
            <li>
              <button
                type="button"
                class="text-bad text-left enabled:hover:underline"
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
