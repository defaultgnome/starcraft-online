export function Toggle(props: {
  label: string;
  checked: boolean;
  onChange: (checked: boolean) => void;
  disabled?: boolean;
  title?: string;
}) {
  // The ::before widens the hit area to 44px without changing the look (::after is the knob).
  return (
    <button
      type="button"
      role="switch"
      aria-checked={props.checked ? "true" : "false"}
      aria-label={props.label}
      title={props.title}
      class={[
        "tog before:absolute before:-inset-2.5 disabled:cursor-default disabled:opacity-40",
        { on: props.checked },
      ]}
      disabled={props.disabled}
      onClick={() => props.onChange(!props.checked)}
    />
  );
}
