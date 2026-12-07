import { createSignal, Show, untrack } from "solid-js";
import type { TableSettings } from "../../gen/api";
import { TextField } from "../../ui/TextField";
import { MapPreview } from "./MapPreview";
import { OptionRow } from "./OptionRow";
import {
  clock_range_minutes,
  minerals_range,
  parseWhole,
  type TimerChoice,
  timer_minutes,
  timerChoice,
  withMinerals,
} from "./table-view";

export function MatchSettings(props: {
  settings: TableSettings;
  /** Only the host changes settings. */
  locked: boolean;
  onChange: (settings: TableSettings) => void;
}) {
  // "Custom" is chosen before a custom number exists.
  const [custom_clock, setCustomClock] = createSignal(false);
  const [custom_size, setCustomSize] = createSignal(false);
  const timer = (): TimerChoice =>
    custom_clock() ? "custom" : timerChoice(props.settings.clock_minutes);
  const size = (): "1k" | "2k" | "custom" => {
    const minerals = props.settings.minerals_limit;
    if (custom_size() || (minerals !== 1000 && minerals !== 2000)) return "custom";
    return minerals === 1000 ? "1k" : "2k";
  };
  const options = <T extends string>(entries: [T, string][]) =>
    entries.map(([value, label]) => ({ value, label, disabled: props.locked }));
  return (
    <div class="flex flex-col gap-4">
      <h2 class="h2 text-base">Match settings</h2>
      <OptionRow
        label="Timer"
        value={timer()}
        options={options<TimerChoice>([
          ["none", "No limit"],
          ["long", "Long"],
          ["short", "Short"],
          ["custom", "Custom"],
        ])}
        onChange={(choice) => {
          setCustomClock(choice === "custom");
          if (choice === "custom") return;
          props.onChange({ ...props.settings, clock_minutes: timer_minutes[choice] });
        }}
      />
      <Show when={timer() === "custom"}>
        <NumberField
          label="Minutes per player"
          value={props.settings.clock_minutes}
          range={clock_range_minutes}
          disabled={props.locked}
          onCommit={(clock_minutes) => props.onChange({ ...props.settings, clock_minutes })}
        />
      </Show>
      <OptionRow
        label="Mode"
        value={props.settings.ranked ? "ranked" : "casual"}
        options={options([
          ["casual", "Casual"],
          ["ranked", "Ranked"],
        ])}
        onChange={(mode) => props.onChange({ ...props.settings, ranked: mode === "ranked" })}
      />
      <OptionRow
        label="Resources"
        value={size()}
        options={options<"1k" | "2k" | "custom">([
          ["1k", "1k"],
          ["2k", "2k"],
          ["custom", "Custom"],
        ])}
        onChange={(choice) => {
          setCustomSize(choice === "custom");
          if (choice === "custom") return;
          props.onChange(withMinerals(props.settings, choice === "1k" ? 1000 : 2000));
        }}
      />
      <Show when={size() === "custom"}>
        <NumberField
          label="Resource limit"
          value={props.settings.minerals_limit}
          range={minerals_range}
          disabled={props.locked}
          onCommit={(minerals) => props.onChange(withMinerals(props.settings, minerals))}
        />
      </Show>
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

/** Sends a number once it is typed in full and in range. */
function NumberField(props: {
  label: string;
  value: number | null;
  range: readonly [number, number];
  disabled: boolean;
  onCommit: (value: number) => void;
}) {
  const [text, setText] = createSignal(untrack(() => String(props.value ?? "")));
  const [left, setLeft] = createSignal(false);
  const commit = () => {
    setLeft(true);
    const value = parseWhole(text(), props.range);
    if (value !== null && value !== props.value) props.onCommit(value);
  };
  return (
    <div onFocusOut={commit} onKeyDown={(event) => event.key === "Enter" && commit()}>
      <TextField
        label={props.label}
        value={text()}
        onInput={setText}
        disabled={props.disabled}
        error={
          left() && parseWhole(text(), props.range) === null
            ? `A number from ${props.range[0]} to ${props.range[1]}`
            : undefined
        }
      />
    </div>
  );
}
