import { Button } from "../../ui/Button";

/** The pick button of a card chosen once: "Add" until it is held, then "Remove". */
export function AddRemove(props: {
  name: string;
  chosen: boolean;
  /** No room for another: only taking one back is possible. */
  full?: boolean;
  onToggle: () => void;
}) {
  return (
    <Button size="small" disabled={props.full && !props.chosen} onClick={() => props.onToggle()}>
      {props.chosen ? "Remove" : "Add"}
      <span class="sr-only"> {props.name}</span>
    </Button>
  );
}
