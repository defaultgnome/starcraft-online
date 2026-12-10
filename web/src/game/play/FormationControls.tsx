// How the Models after the Leading Model are placed: by the engine, or keeping the Unit's shape.
import { Show } from "solid-js";
import { ChipGroup } from "../../ui/ChipGroup";
import { IconButton } from "../../ui/IconButton";
import type { Play } from "./play-state";

export function FormationControls(props: { play: Play }) {
  return (
    <Show when={props.play.formationShown()}>
      <div class="flex items-center gap-2 whitespace-nowrap">
        <ChipGroup
          label="Formation"
          layout="compact"
          options={[
            { value: "auto", label: "Auto" },
            { value: "keep", label: "Keep shape" },
          ]}
          value={props.play.formation()}
          onChange={(mode) => props.play.setFormation(mode)}
        />
        <IconButton
          icon="reset"
          size={14}
          label="Reset hand placements"
          disabled={!props.play.hasPlaced()}
          onClick={() => props.play.resetPlaced()}
        />
      </div>
    </Show>
  );
}
