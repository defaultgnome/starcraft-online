import { settings, updateSettings } from "../../data/settings";
import { settings_default } from "../../data/settings-schema";
import { isPhone } from "../../media";
import { Checkbox } from "../../ui/Checkbox";
import { ChipGroup } from "../../ui/ChipGroup";
import { Row, SliderRow } from "./rows";

const chip_row = [
  "max-md:!flex-col max-md:!items-stretch max-md:!gap-3",
  "[&_legend]:sr-only max-md:[&_label]:flex-1",
];

export default function Video() {
  const video = () => settings().video;
  const defaults = settings_default.video;
  return (
    <>
      <Row title="Theme" description="Interface colors, by faction." class={chip_row}>
        <ChipGroup
          label="Theme"
          options={[
            { value: "terran", label: "Terran" },
            { value: "zerg", label: "Zerg" },
            { value: "protoss", label: "Protoss" },
          ]}
          value={settings().theme}
          onChange={(theme) => updateSettings({ theme })}
        />
      </Row>
      <SliderRow
        label="Game speed"
        min={25}
        max={200}
        step={5}
        value={video().game_speed_percent}
        onInput={(value) => updateSettings({ video: { game_speed_percent: value } })}
        format={(value) => `${(value / 100).toFixed(2)}x`}
        onReset={() =>
          updateSettings({ video: { game_speed_percent: defaults.game_speed_percent } })
        }
      />
      <Row
        title="Effects"
        description="Glows, particles and screen shake on the table."
        class={chip_row}
      >
        <ChipGroup
          label="Effects"
          options={[
            { value: "full", label: "Full" },
            { value: "subtle", label: "Subtle" },
            { value: "off", label: "Off" },
          ]}
          value={video().effects}
          onChange={(effects) => updateSettings({ video: { effects } })}
        />
      </Row>
      <Row title="Reduced motion" description="Stop animations and transitions.">
        <Checkbox
          label="Reduced motion"
          checked={settings().reduced_motion}
          onChange={(reduced_motion) => updateSettings({ reduced_motion })}
        />
      </Row>
      <Row
        title="Data on hover"
        description={`How much unit info appears when you ${
          isPhone() ? "tap and hold" : "hover"
        } a model.`}
        class={chip_row}
      >
        <ChipGroup
          label="Data on hover"
          options={[
            { value: "full", label: "Full info" },
            { value: "minimal", label: "Minimalist" },
          ]}
          value={video().hover_data}
          onChange={(hover_data) => updateSettings({ video: { hover_data } })}
        />
      </Row>
      <SliderRow
        label="Hover duration"
        min={50}
        max={1000}
        step={10}
        value={video().hover_delay_ms}
        onInput={(value) => updateSettings({ video: { hover_delay_ms: value } })}
        format={(value) => `${(value / 1000).toFixed(2)} sec`}
        onReset={() => updateSettings({ video: { hover_delay_ms: defaults.hover_delay_ms } })}
      />
    </>
  );
}
