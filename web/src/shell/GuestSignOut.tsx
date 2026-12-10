import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";

/** Signing out ends a guest for good, so it asks first. */
export function GuestSignOut(props: {
  open: boolean;
  pending?: boolean;
  onClose: () => void;
  onConfirm: () => void;
}) {
  return (
    <Dialog open={props.open} onClose={() => props.onClose()} title="Sign out?">
      <p class="t1 mt-0">
        Signing out ends your guest session. Your lists and any unfinished game are lost.
      </p>
      <div class="flex justify-end gap-3">
        <Button size="small" onClick={() => props.onClose()}>
          Cancel
        </Button>
        <Button
          color="danger"
          size="small"
          disabled={props.pending}
          onClick={() => {
            props.onClose();
            props.onConfirm();
          }}
        >
          {props.pending ? "Signing out…" : "Sign out"}
        </Button>
      </div>
    </Dialog>
  );
}
