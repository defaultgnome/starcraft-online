import { createUniqueId, For } from "solid-js";
import { isPhone } from "../media";

/** Native radios under the chips, so arrow keys and screen readers work unaided. */
export function ChipGroup<T extends string>(props: {
  label: string;
  options: { value: T; label: string; disabled?: boolean }[];
  value: T;
  onChange: (value: T) => void;
  /** `inline`: on desktop the label sits beside the chips, which may wrap. `compact`: one row. */
  layout?: "stacked" | "inline" | "compact";
}) {
  const name = createUniqueId();
  return (
    <fieldset class={["min-w-0", { "flex items-center gap-2": props.layout === "compact" }]}>
      <legend
        class={[
          props.layout === "compact" ? "tl float-left text-xs" : "cap t1 mb-2",
          { "md:float-left md:!mb-0 md:w-[114px] md:leading-[38px]": props.layout === "inline" },
        ]}
      >
        {props.label}
      </legend>
      <div
        class={[
          "flex",
          props.layout === "compact" ? "gap-px" : "gap-2.5",
          { "flex-wrap": props.layout === "inline" },
        ]}
      >
        <For each={props.options}>
          {(option) => (
            <label
              class={[
                "fr chip flex items-center justify-center has-[:focus-visible]:outline",
                { "!h-7 !px-2.5 text-xs": props.layout === "compact" },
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
