import type { JSX } from "@solidjs/web";
import { Button } from "./Button";
import { Dialog } from "./Dialog";

/** A yes/no question. Cancel has the focus: Enter on a fresh dialog must not confirm. */
export function ConfirmDialog(props: {
  open: boolean;
  title: string;
  body: JSX.Element;
  /** The confirm button's label. */
  action: string;
  /** The confirm button's meaning. Default: `danger`. */
  color?: "primary" | "danger";
  /** Default: "Cancel". */
  cancel?: string;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  return (
    <Dialog open={props.open} onClose={() => props.onCancel()} title={props.title}>
      <p class="t1 mt-0 mb-6">{props.body}</p>
      <div class="flex flex-wrap justify-end gap-3">
        <Button size="small" color="secondary" autofocus onClick={() => props.onCancel()}>
          {props.cancel ?? "Cancel"}
        </Button>
        <Button size="small" color={props.color ?? "danger"} onClick={() => props.onConfirm()}>
          {props.action}
        </Button>
      </div>
    </Dialog>
  );
}
