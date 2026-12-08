// Inputs that commit when the player is done (blur or Enter), so one edit is one undo step.
import type { JSX } from "@solidjs/web";
import { createUniqueId } from "solid-js";

function Labelled(props: { label: string; id: string; children: JSX.Element }) {
  return (
    <div class="flex min-w-0 flex-col gap-1">
      <label for={props.id} class="cap t1">
        {props.label}
      </label>
      {props.children}
    </div>
  );
}

export function CommitText(props: {
  label: string;
  value: string;
  onCommit: (value: string) => void;
  disabled?: boolean;
}) {
  const id = createUniqueId();
  return (
    <Labelled label={props.label} id={id}>
      <div class={["inp", { "is-off": props.disabled }]}>
        <input
          id={id}
          type="text"
          value={props.value}
          disabled={props.disabled}
          onChange={(event) => props.onCommit(event.currentTarget.value)}
        />
      </div>
    </Labelled>
  );
}

export function CommitNumber(props: {
  label: string;
  value: number;
  step?: number;
  min?: number;
  max?: number;
  onCommit: (value: number) => void;
  disabled?: boolean;
}) {
  const id = createUniqueId();
  return (
    <Labelled label={props.label} id={id}>
      <div class={["inp", { "is-off": props.disabled }]}>
        <input
          id={id}
          type="number"
          value={props.value}
          step={props.step}
          min={props.min}
          max={props.max}
          disabled={props.disabled}
          onChange={(event) => {
            const parsed = Number(event.currentTarget.value);
            if (Number.isFinite(parsed)) props.onCommit(parsed);
            // A refused edit leaves the old value in the box.
            event.currentTarget.value = String(props.value);
          }}
        />
      </div>
    </Labelled>
  );
}

export function CommitArea(props: {
  label: string;
  value: string;
  onCommit: (value: string) => void;
}) {
  const id = createUniqueId();
  return (
    <Labelled label={props.label} id={id}>
      <textarea
        id={id}
        rows={3}
        class="inp text-t0 h-auto min-h-16 w-full resize-y py-2 text-[15px] outline-none"
        value={props.value}
        onChange={(event) => props.onCommit(event.currentTarget.value)}
      />
    </Labelled>
  );
}
