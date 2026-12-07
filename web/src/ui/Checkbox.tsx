import { Show } from "solid-js";
import { Icon } from "./Icon";

export function Checkbox(props: {
  label: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
  disabled?: boolean;
}) {
  return (
    <button
      type="button"
      role="checkbox"
      aria-checked={props.checked ? "true" : "false"}
      aria-label={props.label}
      class={[
        "cbx relative before:absolute before:-inset-2.5",
        "disabled:cursor-default disabled:opacity-40",
        { on: props.checked },
      ]}
      disabled={props.disabled}
      onClick={() => props.onChange(!props.checked)}
    >
      <Show when={props.checked}>
        <Icon name="check" size={14} />
      </Show>
    </button>
  );
}
