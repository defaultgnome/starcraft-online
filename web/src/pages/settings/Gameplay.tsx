import { For } from "solid-js";
import { settings, updateSettings } from "../../data/settings";
import { settings_default } from "../../data/settings-schema";
import type { SettingsGameplay } from "../../gen/api";
import { settings_dice_hold_ms_max } from "../../gen/limits";
import { Checkbox } from "../../ui/Checkbox";
import { Label, SliderRow } from "./rows";

interface Option {
  label: string;
  description?: string;
  /** Without one the option is not built yet: shown, off and disabled. */
  key?: Exclude<keyof SettingsGameplay, "dice_hold_ms">;
}

const options: Option[] = [
  {
    label: "Ask to deploy models in coherency automatically",
    description: "When you move a unit, place all its unplaced models in coherency.",
  },
  { label: "Confirm pass while units can still activate" },
  { label: "Always show units in reserve", key: "always_show_reserve" },
  { label: "Always show the units killed tab", key: "always_show_killed" },
  {
    label: "Show card abilities in the unit action ring",
    description:
      "When activating a model, list its card abilities among the available actions. " +
      "You can always trigger them from the card itself.",
  },
  { label: "Show dice rolls", key: "show_dice_rolls" },
  { label: "Instant dice", description: "Skip the roll animation.", key: "instant_dice" },
  { label: "Play a sound on your turn", key: "turn_sound" },
];

export default function Gameplay() {
  return (
    <div class="flex flex-col gap-2.5 pt-4">
      <For each={options}>
        {(option) => {
          const checked = () =>
            option.key === undefined ? false : settings().gameplay[option.key];
          return (
            <div class={["fr row !h-auto !gap-5 !px-4 !py-3.5", { "is-hover": checked() }]}>
              <Label title={option.label} description={option.description} />
              <Checkbox
                label={option.label}
                checked={checked()}
                disabled={option.key === undefined}
                title={option.key === undefined ? "Coming later" : undefined}
                onChange={(value) => {
                  if (option.key) updateSettings({ gameplay: { [option.key]: value } });
                }}
              />
            </div>
          );
        }}
      </For>
      <SliderRow
        label="Dice time on screen"
        min={0}
        max={settings_dice_hold_ms_max}
        step={100}
        disabled={!settings().gameplay.show_dice_rolls}
        value={settings().gameplay.dice_hold_ms}
        onInput={(value) => updateSettings({ gameplay: { dice_hold_ms: value } })}
        format={(value) => (value === 0 ? "Not shown" : `${(value / 1000).toFixed(1)} sec`)}
        onReset={() =>
          updateSettings({ gameplay: { dice_hold_ms: settings_default.gameplay.dice_hold_ms } })
        }
      />
    </div>
  );
}
