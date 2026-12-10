// New map: a name and a battlefield size (a preset or custom inches).
import { byId } from "../../data/ids";
import { createSignal, Show } from "solid-js";
import { Button } from "../../ui/Button";
import { ChipGroup } from "../../ui/ChipGroup";
import { Dialog } from "../../ui/Dialog";
import { TextField } from "../../ui/TextField";
import { toast } from "../../ui/toast";
import { battlefield_side_max, units_per_inch } from "../limits";
import { battlefield_presets, type EditorState, emptyState } from "../editor/state";

type SizeChoice = "standard" | "skirmish" | "custom";

const choices: { value: SizeChoice; label: string }[] = [
  { value: "standard", label: "Standard 54 x 36" },
  { value: "skirmish", label: "Skirmish 36 x 36" },
  { value: "custom", label: "Custom" },
];

export function NewMapDialog(props: {
  open: boolean;
  onClose: () => void;
  onCreate: (state: EditorState) => void;
}) {
  const [name, setName] = createSignal("New map");
  const [choice, setChoice] = createSignal<SizeChoice>("standard");
  const [width_in, setWidthIn] = createSignal("54");
  const [height_in, setHeightIn] = createSignal("36");

  const create = () => {
    const preset = byId(battlefield_presets, choice());
    const width = preset?.width ?? Math.round(Number(width_in()) * units_per_inch);
    const height = preset?.height ?? Math.round(Number(height_in()) * units_per_inch);
    const fits = (side: number) =>
      Number.isInteger(side) && side >= 1 && side <= battlefield_side_max;
    if (name().trim() === "") toast("Give the map a name", "error");
    else if (!fits(width) || !fits(height)) {
      toast(`Sides run from 0.01 to ${battlefield_side_max / units_per_inch} inches`, "error");
    } else props.onCreate(emptyState(name().trim(), width, height));
  };

  return (
    <Dialog open={props.open} onClose={props.onClose} title="New map">
      <form
        class="flex flex-col gap-4"
        onSubmit={(event) => {
          event.preventDefault();
          create();
        }}
      >
        <TextField label="Name" value={name()} onInput={setName} autofocus />
        <ChipGroup label="Size" options={choices} value={choice()} onChange={setChoice} />
        <Show when={choice() === "custom"}>
          <div class="grid grid-cols-2 gap-3">
            <TextField
              label="Width (in)"
              value={width_in()}
              onInput={setWidthIn}
              inputmode="decimal"
            />
            <TextField
              label="Height (in)"
              value={height_in()}
              onInput={setHeightIn}
              inputmode="decimal"
            />
          </div>
        </Show>
        <div class="flex justify-end gap-3">
          <Button size="small" color="secondary" onClick={props.onClose}>
            Cancel
          </Button>
          <Button size="small" type="submit">
            Create
          </Button>
        </div>
      </form>
    </Dialog>
  );
}
