import { createUniqueId, For } from "solid-js";
import { isPhone } from "../media";

/** Native radios under the chips, so arrow keys and screen readers work unaided. */
export function ChipGroup<T extends string>(props: {
  label: string;
  options: { value: T; label: string; disabled?: boolean }[];
  value: T;
  onChange: (value: T) => void;
}) {
  const name = createUniqueId();
  return (
    <fieldset class="min-w-0">
      <legend class="cap t1 mb-2">{props.label}</legend>
      <div class="flex gap-2.5">
        <For each={props.options}>
          {(option) => (
            <label
              class={[
                "fr chip flex items-center justify-center has-[:focus-visible]:outline",
                {
                  m: isPhone(),
                  "is-sel": props.value === option.value,
                  "is-off": option.disabled,
                },
              ]}
            >
              <input
                type="radio"
                class="sr-only"
                name={name}
                value={option.value}
                checked={props.value === option.value}
                disabled={option.disabled}
                onChange={() => props.onChange(option.value)}
              />
              {option.label}
            </label>
          )}
        </For>
      </div>
    </fieldset>
  );
}
