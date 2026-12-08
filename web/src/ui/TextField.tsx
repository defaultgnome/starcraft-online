import type { JSX } from "@solidjs/web";
import { createSignal, createUniqueId, Show } from "solid-js";
import { Icon } from "./Icon";
import type { IconName } from "./icons";

export function TextField(props: {
  label: string;
  type?: "text" | "password" | "email" | "search";
  value: string;
  onInput: (value: string) => void;
  placeholder?: string;
  autocomplete?: JSX.InputHTMLAttributes<HTMLInputElement>["autocomplete"];
  error?: string;
  icon?: IconName;
  labelExtra?: JSX.Element;
  /** The label is still read out; for search boxes whose placeholder says enough. */
  hideLabel?: boolean;
  /** `tall`: the 46px field of the auth forms (48px on a phone). */
  size?: "default" | "tall";
  disabled?: boolean;
  class?: string;
}) {
  const id = createUniqueId();
  const [revealed, setRevealed] = createSignal(false);
  const type = () => (props.type === "password" && revealed() ? "text" : (props.type ?? "text"));
  return (
    <div class="flex flex-col gap-2">
      <div class={["flex items-baseline justify-between gap-3", { "sr-only": props.hideLabel }]}>
        <label for={id} class="cap t1">
          {props.label}
        </label>
        {props.labelExtra}
      </div>
      <div
        class={[
          "inp",
          props.size === "tall" ? "!h-[46px] max-md:!h-12" : "max-md:!h-11",
          { "is-off": props.disabled },
          props.class,
        ]}
      >
        <input
          id={id}
          type={type()}
          value={props.value}
          placeholder={props.placeholder}
          autocomplete={props.autocomplete}
          disabled={props.disabled}
          aria-invalid={props.error ? "true" : undefined}
          aria-describedby={props.error ? `${id}-error` : undefined}
          onInput={(event) => props.onInput(event.currentTarget.value)}
        />
        <Show when={props.icon}>{(icon) => <Icon name={icon()} size={16} />}</Show>
        <Show when={props.type === "password"}>
          <button
            type="button"
            class={[
              "lk -mr-3 flex size-10 flex-none cursor-pointer items-center justify-center",
              "max-md:size-11",
            ]}
            aria-label={revealed() ? "Hide password" : "Show password"}
            onClick={() => setRevealed((shown) => !shown)}
          >
            <Icon name={revealed() ? "eye-off" : "eye"} size={16} />
          </button>
        </Show>
      </div>
      <Show when={props.error}>
        <span id={`${id}-error`} class="st-eq text-[13px]">
          {props.error}
        </span>
      </Show>
    </div>
  );
}
