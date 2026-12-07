import { ChipGroup } from "../../ui/ChipGroup";

/** A chip group with its label beside it on desktop, above it on phone. */
export function OptionRow<T extends string>(props: {
  label: string;
  options: { value: T; label: string; disabled?: boolean }[];
  value: T;
  onChange: (value: T) => void;
}) {
  return (
    <div
      class={[
        "md:[&_legend]:float-left md:[&_legend]:!mb-0 md:[&_legend]:w-[114px]",
        "md:[&_legend]:leading-[38px] [&_fieldset>div]:flex-wrap",
      ]}
    >
      <ChipGroup
        label={props.label}
        options={props.options}
        value={props.value}
        onChange={props.onChange}
      />
    </div>
  );
}
