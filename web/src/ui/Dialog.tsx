import type { JSX } from "@solidjs/web";
import { createEffect, createUniqueId } from "solid-js";
import { IconButton } from "./IconButton";

export function Dialog(props: {
  open: boolean;
  onClose: () => void;
  title: string;
  children: JSX.Element;
}) {
  let dialog: HTMLDialogElement | undefined;
  const title_id = createUniqueId();
  // A drag that starts in the panel and ends on the backdrop must not close the dialog.
  let pressed_backdrop = false;
  createEffect(
    () => props.open,
    (open) => {
      if (open && !dialog?.open) dialog?.showModal();
      if (!open && dialog?.open) dialog.close();
    },
  );
  return (
    // biome-ignore lint/a11y/useKeyWithClickEvents: backdrop click; Escape closes natively
    <dialog
      ref={(element) => {
        dialog = element;
      }}
      class="text-t2 backdrop:bg-bg0/80 m-auto w-[min(480px,calc(100vw-32px))] bg-transparent p-1"
      aria-labelledby={title_id}
      // Escape closes natively. An owner that stays `open` (still waiting for the server to take
      // the answer) gets the dialog back.
      onClose={() => {
        if (!props.open) return;
        props.onClose();
        queueMicrotask(() => {
          if (props.open && !dialog?.open) dialog?.showModal();
        });
      }}
      // The panel fills the dialog, so a click on the dialog itself is a backdrop click.
      onPointerDown={(event) => {
        pressed_backdrop = event.target === event.currentTarget;
      }}
      onClick={(event) => {
        if (pressed_backdrop && event.target === event.currentTarget) props.onClose();
      }}
    >
      <div class="panel bg-bg1">
        <div class="head">
          <h2 id={title_id} class="h2">
            {props.title}
          </h2>
          <IconButton icon="close" label="Close" onClick={() => props.onClose()} />
        </div>
        <div class="p-6">{props.children}</div>
      </div>
    </dialog>
  );
}
