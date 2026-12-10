import { Show } from "solid-js";
import type { Totals } from "../../gen/engine";
import { Button } from "../../ui/Button";
import { Panel } from "../../ui/Panel";
import { sliderPercent } from "../../ui/values";
import type { Status } from "./list-issues";

const tones = { err: "text-bad", warn: "st-eq", ok: "st-ok" } as const;

/** What the list spends, what is wrong with it, and the Save button. */
export function TotalsBar(props: {
  totals: Totals | null;
  status: Status;
  busy: boolean;
  onSave: () => void;
}) {
  return (
    <Panel label="Totals" class="bg-bg1 sticky bottom-[78px] z-[4] md:bottom-4">
      <div class="flex flex-wrap items-center gap-x-6 gap-y-2 px-4 py-3 max-md:gap-x-4 md:px-6.5">
        <Gauge
          label="Minerals"
          spent={props.totals?.minerals_spent}
          max={props.totals?.minerals_max}
        />
        <Gauge label="Gas" spent={props.totals?.gas_spent} max={props.totals?.gas_max} />
        <div class="flex flex-col">
          <span class="cap tl">Supply</span>
          <span class="num text-lg max-md:text-base">{props.totals?.supply ?? "—"}</span>
        </div>
        <p
          role="status"
          class={[
            "min-w-0 flex-1 text-sm font-semibold max-md:basis-full md:text-right",
            tones[props.status.tone],
          ]}
        >
          {props.status.text}
        </p>
        <Button
          variant="cta"
          color="secondary"
          class="max-md:w-full"
          disabled={props.busy}
          onClick={props.onSave}
        >
          {props.busy ? "Saving…" : "Save list"}
        </Button>
      </div>
    </Panel>
  );
}

/** "1,760 / 2,000" over a bar, or a dash while the engine has not answered. */
function Gauge(props: { label: string; spent: number | undefined; max: number | undefined }) {
  const text = () => {
    if (props.spent === undefined || props.max === undefined) return "—";
    return `${props.spent.toLocaleString("en-US")} / ${props.max.toLocaleString("en-US")}`;
  };
  return (
    <div class="flex w-44 flex-col gap-1 whitespace-nowrap max-md:w-auto max-md:flex-1">
      <div class="flex items-baseline justify-between gap-2 max-md:flex-col max-md:gap-0">
        <span class="cap tl">{props.label}</span>
        <span class="num text-sm">{text()}</span>
      </div>
      <Show when={props.max !== undefined}>
        <div class="track">
          <b style={{ width: `${sliderPercent(props.spent ?? 0, 0, props.max ?? 0)}%` }} />
        </div>
      </Show>
    </div>
  );
}
