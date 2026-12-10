import { Show } from "solid-js";
import type { UnitProfile } from "../../gen/data";
import { ConfirmDialog } from "../../ui/ConfirmDialog";
import { Dialog } from "../../ui/Dialog";
import { UnitSheet } from "./UnitSheet";
import type { Draft } from "./useDraft";
import type { useSaveList } from "./useSaveList";
import type { useUnsavedGuard } from "./useUnsavedGuard";

/** The Unit data and the three questions the editor asks. */
export function EditorDialogs(props: {
  shown: UnitProfile | null;
  onHide: () => void;
  draft: Draft;
  saving: ReturnType<typeof useSaveList>;
  guard: ReturnType<typeof useUnsavedGuard>;
}) {
  return (
    <>
      <Dialog open={props.shown !== null} onClose={props.onHide} title={props.shown?.name ?? ""}>
        <Show when={props.shown}>{(profile) => <UnitSheet profile={profile()} />}</Show>
      </Dialog>
      <ConfirmDialog
        open={props.saving.asking()}
        title="Override list"
        body="Are you sure? This will override an existing list."
        action="Override"
        onCancel={props.saving.cancel}
        onConfirm={props.saving.confirm}
      />
      <ConfirmDialog
        open={props.draft.askingFaction()}
        title="Change faction"
        body="Changing faction removes every Unit and card from this list."
        action="Remove all"
        onCancel={props.draft.keepFaction}
        onConfirm={props.draft.confirmFaction}
      />
      <ConfirmDialog
        open={props.guard.asking()}
        title="Unsaved changes"
        body="Leave without saving? Your changes will be lost."
        action="Discard"
        onCancel={props.guard.stay}
        onConfirm={props.guard.leave}
      />
    </>
  );
}
