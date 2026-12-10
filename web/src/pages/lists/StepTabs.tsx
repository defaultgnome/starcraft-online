import { For, Show } from "solid-js";
import { Icon } from "../../ui/Icon";
import { counted } from "../../ui/values";
import { type Issue, type Step, STEP_NAMES, STEPS } from "./list-issues";

/** The four steps. Each is marked: red with issues, green without; none until they are known. */
export function StepTabs(props: {
  step: Step;
  note: (step: Step) => string;
  issues: Issue[] | null;
  onChoose: (step: Step) => void;
}) {
  const count = (step: Step) => props.issues?.filter((issue) => issue.step === step).length;
  return (
    <nav aria-label="Steps" class="grid grid-cols-4 gap-1.5 md:gap-3">
      <For each={STEPS}>
        {(step, index) => (
          <button
            type="button"
            class={[
              "fr flex min-w-0 items-center gap-4 px-4 py-3 text-left",
              "max-md:flex-col max-md:gap-1 max-md:px-1 max-md:py-2 max-md:text-center",
              { "is-sel": props.step === step },
            ]}
            aria-pressed={props.step === step ? "true" : "false"}
            onClick={() => props.onChoose(step)}
          >
            <span class="num tl text-xl max-md:text-base">0{index() + 1}</span>
            <span class="flex min-w-0 flex-1 flex-col">
              <span class="h2 text-sm max-md:text-[10px]">{STEP_NAMES[step]}</span>
              <span class="tl text-xs max-md:hidden">{props.note(step)}</span>
            </span>
            <Show when={count(step) !== undefined}>
              <Show
                when={count(step)}
                fallback={
                  <span class="st-ok flex">
                    <Icon name="check" size={16} />
                    <span class="sr-only">No issues</span>
                  </span>
                }
              >
                {(issues) => (
                  <span class="text-bad flex">
                    <Icon name="alert" size={16} />
                    <span class="sr-only">{counted(issues(), "issue")}</span>
                  </span>
                )}
              </Show>
            </Show>
          </button>
        )}
      </For>
    </nav>
  );
}
