import { ConfirmDialog } from "../ui/ConfirmDialog";

/** Signing out ends a guest for good, so it asks first. */
export function GuestSignOut(props: { open: boolean; onClose: () => void; onConfirm: () => void }) {
  return (
    <ConfirmDialog
      open={props.open}
      title="Sign out?"
      body="Signing out ends your guest session. Your lists and any unfinished game are lost."
      action="Sign out"
      onCancel={() => props.onClose()}
      onConfirm={() => {
        props.onClose();
        props.onConfirm();
      }}
    />
  );
}
