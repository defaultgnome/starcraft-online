import { Show } from "solid-js";
import type { ListValidation } from "../../gen/api";
import { Button } from "../../ui/Button";
import { Panel } from "../../ui/Panel";
import type { listTotals } from "./list-math";

type Totals = ReturnType<typeof listTotals>;

/** What the list spends, whether it is legal, and the Save button. */
export function TotalsBar(props: {
  totals: Totals;
  validation: ListValidation | null;
  problem: string | null;
  blocked: boolean;
  busy: boolean;
  onSave: () => void;
}) {
  const totals = () => props.totals;
  return (
    <Panel label="Totals" class="bg-bg1 sticky bottom-[78px] z-[4] md:bottom-4">
      <div class="flex flex-wrap items-center gap-x-6 gap-y-2 px-4 max-md:gap-x-4 py-3 md:px-6.5">
        <span class="num text-lg max-md:text-base">
          {spent(totals()?.minerals_spent, totals()?.minerals_max)} minerals
        </span>
        <span class="num text-lg max-md:text-base">
          {spent(totals()?.gas_spent, totals()?.gas_max)} gas
        </span>
        <span class="num text-lg max-md:text-base">{totals()?.supply ?? "—"} Supply</span>
        <Status validation={props.validation} problem={props.problem} />
        <Button
          variant="cta"
          color="secondary"
          class="ml-auto max-md:w-full"
          disabled={props.blocked}
          onClick={props.onSave}
        >
          {props.busy ? "Saving" : "Save list"}
        </Button>
      </div>
    </Panel>
  );
}

/** "1,760 / 2,000", or a dash while the engine has not answered. */
function spent(value: number | undefined, max: number | undefined): string {
  if (value === undefined || max === undefined) return "—";
  return `${value.toLocaleString("en-US")} / ${max.toLocaleString("en-US")}`;
}

function Status(props: { validation: ListValidation | null; problem: string | null }) {
  return (
    <span class="text-sm" role="status">
      <Show when={props.validation} fallback={<span class="tl">{props.problem}</span>}>
        {(result) => (
          <span class={result().legal ? "st-ok" : "st-eq"}>
            {result().legal ? "Saved · legal list" : result().problems.join(" ")}
          </span>
        )}
      </Show>
    </span>
  );
}
