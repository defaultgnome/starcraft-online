import { isPhone } from "../media";
import { FactionMark } from "./FactionMark";
import { FACTION_NAMES, type FactionChoice } from "./values";

export function FactionTile(props: {
  faction: FactionChoice;
  selected: boolean;
  onSelect: () => void;
  disabled?: boolean;
  class?: string;
}) {
  return (
    <button
      type="button"
      class={[
        "fr tile",
        { m: isPhone(), "is-sel": props.selected, "is-off": props.disabled },
        props.class,
      ]}
      aria-pressed={props.selected ? "true" : "false"}
      disabled={props.disabled}
      onClick={() => props.onSelect()}
    >
      <FactionMark faction={props.faction} />
      <span class="cap">{FACTION_NAMES[props.faction]}</span>
    </button>
  );
}
