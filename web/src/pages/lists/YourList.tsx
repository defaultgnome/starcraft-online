import { For, Show } from "solid-js";
import type { ListInput } from "../../gen/api";
import type { ContentData, UnitProfile } from "../../gen/data";
import type { ListReport, ListUnitLine } from "../../gen/engine";
import { IconButton } from "../../ui/IconButton";
import { Panel } from "../../ui/Panel";
import { EmptyState } from "../../ui/states";
import type { Step } from "./list-issues";
import { slotCounts } from "./list-math";
import { heldIn, pickedIn } from "./picked";
import { Units } from "./Units";

/** What the list holds of the current step, each with a way to take it out. */
export function YourList(props: {
  step: Step;
  content: ContentData;
  draft: ListInput;
  lines: readonly ListUnitLine[] | null;
  /** Null until the engine has answered; then Tactical and Units show the Army Slots. */
  report: ListReport | null;
  onChange: (patch: Partial<ListInput>) => void;
  onShow: (profile: UnitProfile) => void;
}) {
  const held = () => heldIn(props.step, props.draft, props.content);
  return (
    <Panel
      head={
        <>
          <h2 class="h2 text-lg">Your list</h2>
          <span class="tl text-sm">{held()} in this step</span>
        </>
      }
    >
      <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">
        <Show when={props.step === "tactical" || props.step === "units" ? props.report : null}>
          {(report) => (
            <p class="tl flex flex-wrap gap-x-4 text-sm">
              <For each={slotCounts(report())}>
                {(each) => (
                  <span class="num">
                    <span class="capitalize">{each.slot}</span> {each.used}/{each.open}
                  </span>
                )}
              </For>
            </p>
          )}
        </Show>
        <Show
          when={props.step !== "units"}
          fallback={
            <Units
              units={props.draft.units}
              lines={props.lines}
              profiles={props.content.units}
              onChange={(units) => props.onChange({ units })}
              onShow={props.onShow}
            />
          }
        >
          <For
            each={pickedIn(props.step, props.draft, props.content)}
            fallback={<EmptyState title="Nothing picked in this step" />}
            keyed={(item) => item.id}
          >
            {(item) => (
              <div class="fr row py-2">
                <div class="flex min-w-0 flex-1 flex-col leading-tight">
                  <span class="rt text-base">{item().name}</span>
                  <span class="tl text-[13px]">{item().line}</span>
                </div>
                <IconButton
                  icon="close"
                  label={`Remove ${item().name}`}
                  onClick={() => props.onChange(item().without)}
                />
              </div>
            )}
          </For>
        </Show>
      </div>
    </Panel>
  );
}
