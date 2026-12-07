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
}) {
  return (
    <div class="flex items-center gap-4">
      <div class="rngw max-md:min-h-11">
        <input
          type="range"
          class="rng"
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
      <span class="fr val flex items-center">{props.format(props.value)}</span>
      <Show when={props.onReset}>
        <button type="button" class="lk min-h-11 cursor-pointer" onClick={() => props.onReset?.()}>
          Reset
        </button>
      </Show>
    </div>
  );
}
