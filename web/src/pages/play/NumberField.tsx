import { createSignal } from "solid-js";
import { TextField } from "../../ui/TextField";
import { parseWhole } from "./table-view";

/** Sends a number once it is typed in full and in range. */
export function NumberField(props: {
  label: string;
  value: number | null;
  range: readonly [number, number];
  disabled: boolean;
  onCommit: (value: number) => void;
}) {
  const [text, setText] = createSignal(() => String(props.value ?? ""));
  const [left, setLeft] = createSignal(false);
  const commit = () => {
    setLeft(true);
    const value = parseWhole(text(), props.range);
    if (value !== null && value !== props.value) props.onCommit(value);
  };
  return (
    // biome-ignore lint/a11y/noStaticElementInteractions: only hears the TextField inside
    <div onFocusOut={commit} onKeyDown={(event) => event.key === "Enter" && commit()}>
      <TextField
        label={props.label}
        value={text()}
        onInput={setText}
        disabled={props.disabled}
        inputmode="numeric"
        maxlength={String(props.range[1]).length}
        error={
          left() && parseWhole(text(), props.range) === null
            ? `A number from ${props.range[0]} to ${props.range[1]}`
            : undefined
        }
      />
    </div>
  );
}
