import { For } from "solid-js";
import { settings, updateSettings } from "../../data/settings";
import type { SettingsAudio } from "../../gen/api";
import { SliderRow } from "./rows";

const channels: [keyof SettingsAudio, string][] = [
  ["master_percent", "Master"],
  ["game_percent", "Game sound"],
  ["interface_percent", "Interface sound"],
  ["music_percent", "Background music"],
  ["speech_percent", "Unit speech"],
  ["abilities_percent", "Abilities"],
];

export default function Audio() {
  return (
    <For each={channels}>
      {([key, label]) => (
        <SliderRow
          label={label}
          min={0}
          max={100}
          value={settings().audio[key]}
          onInput={(value) => updateSettings({ audio: { [key]: value } })}
          format={(value) => `${value}%`}
        />
      )}
    </For>
  );
}
