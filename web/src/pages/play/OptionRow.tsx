import { ChipGroup } from "../../ui/ChipGroup";

/** A chip group with its label beside it on desktop, above it on phone. */
export function OptionRow<T extends string>(props: {
  label: string;
  options: { value: T; label: string; disabled?: boolean }[];
  value: T;
  onChange: (value: T) => void;
}) {
  return <ChipGroup layout="inline" {...props} />;
}
