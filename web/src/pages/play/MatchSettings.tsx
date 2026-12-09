import { createSignal, Show } from "solid-js";
import { Async } from "../../data/Async";
import { useContentData } from "../../data/content";
import { customStart } from "../../engine/custom-start";
import { useEngine } from "../../engine/use-engine";
import type { TableSettings } from "../../gen/api";
import { mapAfter, mapsFor } from "./map-choice";
import { MapSetting } from "./MapSetting";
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
  /** Opened from a saved game: only the timer is the host's to change. */
  resumed?: boolean;
  onChange: (change: Partial<TableSettings>) => void;
}

export function MatchSettings(props: Props) {
  const content = useContentData();
  // A new size takes the table to a map that fits it.
  const changeSize = (change: Partial<TableSettings>) => {
    const data = content.isSuccess ? content.data : undefined;
    if (!data || !change.limits) return props.onChange(change);
    const maps = mapsFor(data.maps, data.deployment_cards, change.limits);
    props.onChange({ ...change, map: mapAfter(props.settings.map, maps) });
  };
  return (
    <div class={["flex flex-col gap-4", { "opacity-50": props.locked }]}>
      <h2 class="h2 text-base">Match settings</h2>
      <TimerSetting {...props} />
      <OptionRow
        label="Mode"
        value={props.settings.ranked ? "ranked" : "casual"}
        options={options(props.locked || !!props.resumed, [
          ["casual", "Casual"],
          ["ranked", "Ranked"],
        ])}
        onChange={(mode) => props.onChange({ ranked: mode === "ranked" })}
      />
      <Show
        when={!props.resumed}
        fallback={<p class="tl m-0 text-[13px]">Resumed game: lists, limits and map are saved.</p>}
      >
        <SizeSetting {...props} onChange={changeSize} />
        <Async query={content}>
          {(data) => (
            <MapSetting
              settings={props.settings}
              maps={mapsFor(data().maps, data().deployment_cards, props.settings.limits)}
              locked={props.locked}
              onChange={(map) => props.onChange({ map })}
            />
          )}
        </Async>
      </Show>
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
