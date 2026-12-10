import { createSignal, For, Show } from "solid-js";
import { settings, updateSettings } from "../../data/settings";
import { settings_default } from "../../data/settings-schema";
import type { SettingsControls } from "../../gen/api";
import { isPhone } from "../../media";
import { Button } from "../../ui/Button";
import { Checkbox } from "../../ui/Checkbox";
import { toast } from "../../ui/toast";
import { keyLabel } from "../../game/key-label";
import { rebind } from "./key-binding";
import { Label } from "./rows";

interface Action {
  label: string;
  description?: string;
  /** Rebindable actions only. */
  action?: keyof SettingsControls;
  fixed_key?: () => string;
  pinned?: boolean;
}

const actions: Action[] = [
  {
    label: "Confirm",
    description: "Sends what you have picked.",
    fixed_key: () => "Enter",
  },
  {
    label: "Pass",
    description: "Passes, ends the Activation or declines a reaction; Confirm still needed.",
    fixed_key: () => "Space",
  },
  {
    label: "Back",
    description: "Steps back: un-arms a Pass or Action, or returns to picking a Unit.",
    fixed_key: () => "Esc",
  },
  { label: "Previous unit", fixed_key: () => "Q" },
  { label: "Next unit", fixed_key: () => "R" },
  { label: "Show data", fixed_key: () => (isPhone() ? "Hold" : "Right click") },
  { label: "Open ruler", action: "ruler", pinned: true },
  { label: "Show line of sight", action: "line_of_sight", pinned: true },
  { label: "Show grid", action: "grid" },
  { label: "Show Zones of Influence", action: "zones" },
  {
    label: "Action ring petals",
    description: "Digits 1 to 9 fire the petals.",
    fixed_key: () => "1–9",
  },
];

const columns = [
  "!grid grid-cols-[minmax(0,1fr)_76px_44px] items-center !gap-3",
  "md:grid-cols-[minmax(0,1fr)_170px_130px] md:!gap-4",
];

export default function Controls() {
  return (
    <>
      <div class={["cap td pt-4 pb-2.5 !text-[10px]", columns]}>
        <span>Action</span>
        <span>Key</span>
        <span class="text-center">{isPhone() ? "Pin" : "Pin to taskbar"}</span>
      </div>
      <For each={actions}>{(item) => <ActionRow item={item} />}</For>
      <div class="flex flex-col items-center gap-4 pt-4 md:flex-row md:justify-between">
        <span class="tl text-[13px]">{isPhone() ? "Tap" : "Click"} a key to rebind it.</span>
        <Button
          size="small"
          class="max-md:w-full"
          onClick={() => updateSettings({ controls: settings_default.controls })}
        >
          Reset to defaults
        </Button>
      </div>
    </>
  );
}

function ActionRow(props: { item: Action }) {
  return (
    <div class={["srow !py-3.5", columns]}>
      <Label title={props.item.label} description={props.item.description} />
      <div>
        <Show
          when={props.item.action}
          fallback={<span class="kbd !cursor-default">{props.item.fixed_key?.()}</span>}
        >
          {(action) => <KeyButton label={props.item.label} action={action()} />}
        </Show>
      </div>
      <div class="flex justify-center">
        <Show when={props.item.pinned !== undefined} fallback={<span class="td">—</span>}>
          {/* Disabled: the settings have nowhere to keep pins. */}
          <Checkbox
            label={`Pin ${props.item.label}`}
            checked={props.item.pinned === true}
            onChange={() => {}}
            title="Coming later"
            disabled
          />
        </Show>
      </div>
    </div>
  );
}

/** Click, then press the new key. Escape or leaving cancels. */
function KeyButton(props: { label: string; action: keyof SettingsControls }) {
  const [listening, setListening] = createSignal(false);
  const key = () => keyLabel(settings().controls[props.action]);

  function capture(event: KeyboardEvent): void {
    if (!listening()) return;
    // Tab and Escape belong to the rebind while it listens.
    event.preventDefault();
    event.stopPropagation();
    setListening(false);
    if (event.code === "Escape") return;
    const next = rebind(settings().controls, props.action, event.code);
    if (next) updateSettings({ controls: next });
    else toast("That key is reserved.", "error");
  }

  return (
    <button
      type="button"
      class="kbd select-none max-md:!h-11"
      aria-label={
        listening() ? `Press a key to rebind ${props.label}` : `Rebind ${props.label}, now ${key()}`
      }
      onClick={(event) => {
        // Safari does not focus a clicked button, and the key press needs the focus.
        event.currentTarget.focus();
        setListening(true);
      }}
      onKeyDown={capture}
      onBlur={() => setListening(false)}
    >
      {listening() ? "…" : key()}
    </button>
  );
}
