import { createSignal, Show } from "solid-js";
import { customStart } from "../../engine/custom-start";
import { useEngine } from "../../engine/use-engine";
import type { TableSettings } from "../../gen/api";
import { MapPreview } from "./MapPreview";
import { NumberField } from "./NumberField";
import { OptionRow } from "./OptionRow";
import {
  clock_range_minutes,
  gas_range,
  limitsFor,
  minerals_range,
  type SizeChoice,
  sizeChoice,
  type TimerChoice,
  timer_minutes,
  timerChoice,
} from "./table-view";

interface Props {
  settings: TableSettings;
  /** Only the host changes settings, and nobody once a player is ready. */
  locked: boolean;
  onChange: (change: Partial<TableSettings>) => void;
}

export function MatchSettings(props: Props) {
  return (
    <div class={["flex flex-col gap-4", { "opacity-50": props.locked }]}>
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

/** Skirmish, Standard, or Custom limits: Custom is not an Engagement Scale. */
function SizeSetting(props: Props) {
  const { engine } = useEngine();
  const custom = () => {
    const limits = props.settings.limits;
    return "custom" in limits ? limits.custom : null;
  };
  return (
    <>
      <OptionRow
        label="Minerals"
        value={sizeChoice(props.settings.limits)}
        options={options<SizeChoice>(props.locked, [
          ["1k", "Skirmish 1k"],
          ["2k", "Standard 2k"],
          ["custom", "Custom"],
        ])}
        onChange={(choice) => {
          const start = customStart(props.settings.limits, engine());
          props.onChange({ limits: limitsFor(choice, props.settings.limits, start) });
        }}
      />
      <Show when={custom()}>
        {(limits) => (
          <>
            <NumberField
              label="Minerals"
              value={limits().minerals_max}
              range={minerals_range}
              disabled={props.locked}
              onCommit={(minerals_max) =>
                props.onChange({ limits: { custom: { ...limits(), minerals_max } } })
              }
            />
            <NumberField
              label="Vespene Gas"
              value={limits().gas_max}
              range={gas_range}
              disabled={props.locked}
              onCommit={(gas_max) =>
                props.onChange({ limits: { custom: { ...limits(), gas_max } } })
              }
            />
          </>
        )}
      </Show>
    </>
  );
}
