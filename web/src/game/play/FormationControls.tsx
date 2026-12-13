// How the Models after the Leading Model are placed: by hand or keeping the Unit's shape (a
// Charge: by the engine), and Auto coherency for the ones left out (#79).
import { Show } from "solid-js";
import { Button } from "../../ui/Button";
import { ChipGroup } from "../../ui/ChipGroup";
import { IconButton } from "../../ui/IconButton";
import { isPath } from "./action-words";
import type { Play } from "./play-state";

export function FormationControls(props: { play: Play }) {
  const moving = () => {
    const action = props.play.action();
    return action !== null && isPath(action);
  };
  return (
    <Show when={props.play.formationShown()}>
      <div class="flex items-center gap-2 whitespace-nowrap">
        <ChipGroup
          label="Formation"
          layout="compact"
          options={[
            { value: "auto", label: moving() ? "By hand" : "Auto" },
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
      <Show when={moving() && props.play.staged() !== null}>
        <Button size="small" color="secondary" onClick={() => props.play.autoCoherency()}>
          Auto coherency
        </Button>
      </Show>
    </Show>
  );
}
