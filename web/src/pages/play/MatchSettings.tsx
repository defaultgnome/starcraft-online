import { createSignal, Show } from "solid-js";
import type { TableSettings } from "../../gen/api";
import { MapPreview } from "./MapPreview";
import { NumberField } from "./NumberField";
import { OptionRow } from "./OptionRow";
import {
  clock_range_minutes,
  mineralsChange,
  minerals_range,
  type TimerChoice,
  timer_minutes,
  timerChoice,
} from "./table-view";

interface Props {
  settings: TableSettings;
  /** Only the host changes settings. */
  locked: boolean;
  onChange: (change: Partial<TableSettings>) => void;
}

export function MatchSettings(props: Props) {
  return (
    <div class="flex flex-col gap-4">
      <h2 class="h2 text-base">Match settings</h2>
      <TimerSetting {...props} />
      <OptionRow
        label="Mode"
        value={props.settings.ranked ? "ranked" : "casual"}
        options={options(props.locked, [
          ["casual", "Casual"],
          ["ranked", "Ranked"],
        ])}
        onChange={(mode) => props.onChange({ ranked: mode === "ranked" })}
      />
      <SizeSetting {...props} />
      <label class="flex flex-col gap-2 md:flex-row md:items-center md:gap-0">
        <span class="cap t1 md:w-[114px]">Map</span>
        {/* One map so far. */}
        <select
          class="inp t0 flex-1 text-[15px] font-semibold max-md:!h-11"
          disabled={props.locked}
        >
          <option value="ashfall_ruins">Ashfall Ruins</option>
        </select>
      </label>
      <MapPreview />
    </div>
  );
}

function options<T extends string>(disabled: boolean, entries: [T, string][]) {
  return entries.map(([value, label]) => ({ value, label, disabled }));
}

function TimerSetting(props: Props) {
  // "Custom" is chosen before a custom number exists.
  const [custom, setCustom] = createSignal(false);
  const timer = (): TimerChoice =>
    custom() ? "custom" : timerChoice(props.settings.clock_minutes);
  return (
    <>
      <OptionRow
        label="Timer"
        value={timer()}
        options={options<TimerChoice>(props.locked, [
          ["none", "No limit"],
          ["long", "Long"],
          ["short", "Short"],
          ["custom", "Custom"],
        ])}
        onChange={(choice) => {
          setCustom(choice === "custom");
          if (choice !== "custom") props.onChange({ clock_minutes: timer_minutes[choice] });
        }}
      />
      <Show when={timer() === "custom"}>
        <NumberField
          label="Minutes per player"
          value={props.settings.clock_minutes}
          range={clock_range_minutes}
          disabled={props.locked}
          onCommit={(clock_minutes) => props.onChange({ clock_minutes })}
        />
      </Show>
    </>
  );
}

function SizeSetting(props: Props) {
  const [custom, setCustom] = createSignal(false);
  const size = (): "1k" | "2k" | "custom" => {
    const minerals = props.settings.minerals_limit;
    if (custom() || (minerals !== 1000 && minerals !== 2000)) return "custom";
    return minerals === 1000 ? "1k" : "2k";
  };
  return (
    <>
      <OptionRow
        label="Resources"
        value={size()}
        options={options<"1k" | "2k" | "custom">(props.locked, [
          ["1k", "1k"],
          ["2k", "2k"],
          ["custom", "Custom"],
        ])}
        onChange={(choice) => {
          setCustom(choice === "custom");
          if (choice !== "custom") props.onChange(mineralsChange(choice === "1k" ? 1000 : 2000));
        }}
      />
      <Show when={size() === "custom"}>
        <NumberField
          label="Resource limit"
          value={props.settings.minerals_limit}
          range={minerals_range}
          disabled={props.locked}
          onCommit={(minerals) => props.onChange(mineralsChange(minerals))}
        />
      </Show>
    </>
  );
}
