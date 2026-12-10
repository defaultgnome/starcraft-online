// Dev-only map builder (`/dev/maps`): draws battlefield terrain and saves `data/maps/*.zon`.
import { useBeforeLeave } from "@solidjs/router";
import { onSettled } from "solid-js";
import { ConflictDialog, SaveAsDialog } from "../maps/page/FileDialogs";
import { createFileState } from "../maps/page/file-state";
import { MapCanvas } from "../maps/page/MapCanvas";
import { MapsToolbar } from "../maps/page/MapsToolbar";
import { NewMapDialog } from "../maps/page/NewMapDialog";
import { createEditorPage } from "../maps/page/page-state";
import { ProblemsList } from "../maps/page/ProblemsList";
import { PropertyPanel } from "../maps/page/PropertyPanel";
import { Preview } from "../maps/preview/Preview";
import { ToolPalette } from "../maps/page/ToolPalette";
import { useTitle } from "../shell/title";
import { ConfirmDialog } from "../ui/ConfirmDialog";
import { Panel } from "../ui/Panel";

export default function DevMaps() {
  useTitle("Map builder");
  const page = createEditorPage();
  const files = createFileState(page);
  // In-app navigation: hold it while edits are unsaved and ask first.
  useBeforeLeave((event) => {
    if (event.defaultPrevented || !files.dirty()) return;
    event.preventDefault();
    void files.confirmDiscard().then((discard) => discard && event.retry(true));
  });

  onSettled(() => {
    const onKey = (event: KeyboardEvent) => page.onKey(event, files.save);
    const onLeave = (event: BeforeUnloadEvent) => {
      if (files.dirty()) event.preventDefault();
    };
    window.addEventListener("keydown", onKey);
    window.addEventListener("beforeunload", onLeave);
    void files.start();
    return () => {
      window.removeEventListener("keydown", onKey);
      window.removeEventListener("beforeunload", onLeave);
    };
  });

  return (
    <main class="flex flex-col gap-4 p-4">
      <MapsToolbar page={page} files={files} />
      <ToolPalette page={page} />
      <div
        class={[
          "grid items-start gap-4",
          "lg:grid-cols-[minmax(0,1fr)_340px]",
          "xl:grid-cols-[minmax(0,1fr)_460px]",
        ].join(" ")}
      >
        <Panel class="h-[70vh] min-h-[420px] overflow-hidden" label="Map canvas">
          <MapCanvas
            scene={page.scene}
            view={page.view}
            onView={page.setView}
            onPointer={page.pointer}
            onDoubleClick={page.closeOutline}
            onCancel={page.abortDrag}
            tool={page.tool}
            gesture={page.gesture}
            onResize={page.resize}
            overlays={page.overlays}
            redraw_token={page.redraw_token}
          />
        </Panel>
        <div class="flex flex-col gap-4">
          <PropertyPanel page={page} />
          <ProblemsList page={page} />
          <Preview page={page} />
        </div>
      </div>
      <NewMapDialog
        open={files.new_open()}
        onClose={() => files.setNewOpen(false)}
        onCreate={files.startNew}
      />
      <SaveAsDialog page={page} files={files} />
      <ConflictDialog files={files} />
      <ConfirmDialog
        open={files.asking() !== null}
        title={files.asking()?.title ?? ""}
        body={files.asking()?.body}
        action={files.asking()?.action ?? ""}
        onCancel={() => files.answer(false)}
        onConfirm={() => files.answer(true)}
      />
    </main>
  );
}
