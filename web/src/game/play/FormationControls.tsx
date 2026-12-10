// How the Models after the Leading Model are placed: by the engine, or keeping the Unit's shape.
import { Show } from "solid-js";
import { ChipButton } from "../../ui/ChipButton";
import type { Play } from "./play-state";

export function FormationControls(props: { play: Play }) {
  return (
    <Show when={props.play.formationShown()}>
      <fieldset
        aria-label="Formation"
        class="m-0 flex min-w-0 flex-wrap items-center gap-1.5 border-0 p-0"
      >
        <span class="tl text-xs">Formation</span>
        <ChipButton
          pressed={props.play.formation() === "auto"}
          title="The engine places the other Models"
          onClick={() => props.play.setFormation("auto")}
        >
          Auto
        </ChipButton>
        <ChipButton
          pressed={props.play.formation() === "keep"}
          title="Every Model keeps its place in the Unit's shape"
          onClick={() => props.play.setFormation("keep")}
        >
          Keep shape
        </ChipButton>
        <ChipButton
          pressed={false}
          disabled={!props.play.hasPlaced()}
          title="Drop the Models placed by hand"
          onClick={() => props.play.resetPlaced()}
        >
          Reset
        </ChipButton>
      </fieldset>
    </Show>
  );
}
