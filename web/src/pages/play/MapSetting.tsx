// The Map row of the match settings and the preview of the chosen map.
import { byId } from "../../data/ids";
import { For, Show } from "solid-js";
import type { TableSettings } from "../../gen/api";
import type { ContentMap, MapId } from "../../gen/data";
import { MapPreview } from "./MapPreview";

interface Props {
  settings: TableSettings;
  /** The maps this table's limits offer. */
  maps: ContentMap[];
  locked: boolean;
  onChange: (map: MapId) => void;
}

export function MapSetting(props: Props) {
  const chosen = () => byId(props.maps, props.settings.map);
  return (
    <>
      <label class="flex flex-col gap-2 md:flex-row md:items-center md:gap-0">
        <span class="cap t1 md:w-[114px]">Map</span>
        <select
          class="inp t0 flex-1 text-[15px] font-semibold max-md:!h-11"
          disabled={props.locked || props.maps.length === 0}
          onChange={(event) => {
            const picked = byId(props.maps, event.currentTarget.value);
            if (picked) props.onChange(picked.id);
          }}
        >
          <For each={props.maps} fallback={<option>No map for this size yet</option>}>
            {(map) => (
              <option value={map.id} selected={map.id === props.settings.map}>
                {map.name}
              </option>
            )}
          </For>
        </select>
      </label>
      <Show when={chosen()}>{(map) => <MapPreview map={map()} />}</Show>
    </>
  );
}
