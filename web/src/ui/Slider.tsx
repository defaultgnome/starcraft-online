import { Show } from "solid-js";
import { sliderPercent } from "./values";

export function Slider(props: {
  label: string;
  min: number;
  max: number;
  step?: number;
  value: number;
  onInput: (value: number) => void;
  format: (value: number) => string;
  onReset?: () => void;
  disabled?: boolean;
  /** `row`: inside a settings row, whose grid takes the parts apart on a phone. */
  layout?: "default" | "row";
}) {
  const row = () => props.layout === "row";
  return (
    <div class={["flex items-center gap-4", { "max-md:contents": row() }]}>
      <div class={["rngw max-md:min-h-11", { "max-md:order-last max-md:col-span-3": row() }]}>
        <input
          type="range"
          class="rng disabled:cursor-default disabled:opacity-40"
          disabled={props.disabled}
          aria-label={props.label}
          aria-valuetext={props.format(props.value)}
          min={props.min}
          max={props.max}
          step={props.step ?? 1}
          value={props.value}
          style={{ "--v": `${sliderPercent(props.value, props.min, props.max)}%` }}
          onInput={(event) => props.onInput(event.currentTarget.valueAsNumber)}
        />
      </div>
      <span
        class={[
          "fr val flex items-center",
          { "max-md:!w-auto max-md:!border-0 max-md:!bg-none max-md:!shadow-none": row() },
        ]}
      >
        {props.format(props.value)}
      </span>
      <Show when={props.onReset}>
        <button
          type="button"
          class={["lk min-h-11", { "text-[11px] font-bold uppercase": row() }]}
          disabled={props.disabled}
          onClick={() => props.onReset?.()}
        >
          Reset
        </button>
      </Show>
    </div>
  );
}
