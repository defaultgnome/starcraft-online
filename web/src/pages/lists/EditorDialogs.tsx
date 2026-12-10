import { Show } from "solid-js";
import type { UnitProfile } from "../../gen/data";
import { Dialog } from "../../ui/Dialog";
import { Confirm } from "./Confirm";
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
      <Dialog open={props.saving.asking()} onClose={props.saving.cancel} title="Override list">
        <Confirm
          body="Are you sure? This will override an existing list."
          action="Override"
          onCancel={props.saving.cancel}
          onConfirm={props.saving.confirm}
        />
      </Dialog>
      <Dialog
        open={props.draft.askingFaction()}
        onClose={props.draft.keepFaction}
        title="Change faction"
      >
        <Confirm
          body="Changing faction removes every Unit and card from this list."
          action="Remove all"
          onCancel={props.draft.keepFaction}
          onConfirm={props.draft.confirmFaction}
        />
      </Dialog>
      <Dialog open={props.guard.asking()} onClose={props.guard.stay} title="Unsaved changes">
        <Confirm
          body="Leave without saving? Your changes will be lost."
          action="Discard"
          onCancel={props.guard.stay}
          onConfirm={props.guard.leave}
        />
      </Dialog>
    </>
  );
}
