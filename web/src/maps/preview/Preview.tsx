// The builder's preview panel: the engine's own load check, line of sight and gap clearance.
import { For, Show } from "solid-js";
import { Button } from "../../ui/Button";
import { Checkbox } from "../../ui/Checkbox";
import { ChipGroup } from "../../ui/ChipGroup";
import { Panel } from "../../ui/Panel";
import { Toggle } from "../../ui/Toggle";
import { all_markers, all_zones, cardFits } from "./deployment";
import type { EditorPage } from "../page/page-state";
import type { ClearanceMode } from "./overlays";
import { createPreview, type Preview as PreviewState } from "./preview-state";

/** Base radius in 1/100 inch for common base diameters (25 mm is 0.98 in across). */
const radius_options = [
  { value: "1", label: "Point" },
  { value: "49", label: "25 mm" },
  { value: "79", label: "40 mm" },
  { value: "118", label: "60 mm" },
];
const size_options = [
  { value: "1", label: "1" },
  { value: "2", label: "2" },
  { value: "3", label: "3" },
];
const clearance_options: { value: ClearanceMode; label: string }[] = [
  { value: "off", label: "Off" },
  { value: "small", label: '1"' },
  { value: "large", label: '3"' },
];

export function Preview(props: { page: EditorPage }) {
  const preview = createPreview(props.page);
  return (
    <Panel head={<h2 class="h2">Preview</h2>} label="Preview">
      <div class="flex flex-col gap-4 p-4 text-[13px]">
        <LoadCheck page={props.page} preview={preview} />
        <DeploymentControls page={props.page} preview={preview} />
        <Show when={preview.loads()}>
          <SightControls page={props.page} preview={preview} />
          <ClearanceControls preview={preview} />
        </Show>
      </div>
    </Panel>
  );
}

function DeploymentControls(props: { page: EditorPage; preview: PreviewState }) {
  const deployment = props.preview.deployment;
  return (
    <label class="flex flex-col gap-1">
      <span class="cap t1">Deployment card</span>
      <select
        class="inp text-t0 outline-none"
        value={deployment.choice()}
        onChange={(event) => deployment.setChoice(event.currentTarget.value)}
      >
        <option class="bg-bg1" value="">
          None
        </option>
        <option class="bg-bg1" value={all_markers}>
          All mission markers
        </option>
        <option class="bg-bg1" value={all_zones}>
          All zones and mission markers
        </option>
        <For each={deployment.cards()}>
          {(card) => (
            <option class="bg-bg1" value={card.id} disabled={!cardFits(card, props.page.present())}>
              {card.name} ({card.battlefield_width_inches} x {card.battlefield_height_inches})
            </option>
          )}
        </For>
      </select>
      <Show when={deployment.failed()}>
        <span class="text-bad">Can't load the deployment cards.</span>
      </Show>
    </label>
  );
}

function LoadCheck(props: { page: EditorPage; preview: PreviewState }) {
  const preview = props.preview;
  return (
    <div class="flex flex-col gap-1" data-load-check>
      <Show when={preview.engine_error()}>
        {(message) => (
          <div class="flex items-center gap-2">
            <span class="text-bad">{message()}</span>
            <Button size="small" onClick={preview.retry}>
              Retry
            </Button>
          </div>
        )}
      </Show>
      <Show when={preview.engine_error() === null && !preview.engine_ready()}>
        <span class="t1">Loading the rules engine…</span>
      </Show>
      <Show when={preview.check().kind === "failed"}>
        <span class="text-bad">{failedMessage(preview)}</span>
      </Show>
      <Show when={preview.loads()}>
        <span class="text-ok">Engine load check passed.</span>
      </Show>
      <Show when={preview.failure()}>
        {(failure) => (
          <button
            type="button"
            class="text-bad text-left enabled:hover:underline"
            disabled={failure().piece === null}
            onClick={() => {
              const piece = failure().piece;
              if (piece !== null) props.page.setSelection([piece]);
            }}
          >
            Engine load check: {failure().message}
          </button>
        )}
      </Show>
    </div>
  );
}

function failedMessage(preview: PreviewState): string {
  const answer = preview.check();
  return answer.kind === "failed" ? answer.message : "";
}

function SightControls(props: { page: EditorPage; preview: PreviewState }) {
  const preview = props.preview;
  const answer = preview.line_of_sight;
  return (
    <div class="flex flex-col gap-2" data-sight>
      {/* biome-ignore lint/a11y/noLabelWithoutControl: the Toggle is a button */}
      <label class="flex items-center gap-2">
        <Toggle label="Line of sight" checked={preview.los_on()} onChange={preview.setLosOn} />
        Line of sight (drag the two points)
      </label>
      <Show when={preview.los_on()}>
        <ChipGroup
          label="Base"
          options={radius_options}
          value={String(preview.sight().radius)}
          onChange={(value) => preview.setSight((s) => ({ ...s, radius: Number(value) }))}
        />
        <ChipGroup
          label="Size"
          options={size_options}
          value={String(preview.sight().size)}
          onChange={(value) => preview.setSight((s) => ({ ...s, size: Number(value) }))}
        />
        {/* biome-ignore lint/a11y/noLabelWithoutControl: the Checkbox is a button */}
        <label class="flex items-center gap-2">
          <Checkbox
            label="Flying"
            checked={preview.sight().flying}
            onChange={(flying) => preview.setSight((s) => ({ ...s, flying }))}
          />
          Flying
        </label>
        <SightResult page={props.page} preview={preview} />
        <Show when={answer().kind === "failed"}>
          <span class="text-bad">{sightFailure(preview)}</span>
        </Show>
      </Show>
    </div>
  );
}

function sightFailure(preview: PreviewState): string {
  const answer = preview.line_of_sight();
  return answer.kind === "failed" ? answer.message : "";
}

function SightResult(props: { page: EditorPage; preview: PreviewState }) {
  const sight = () => {
    const answer = props.preview.line_of_sight();
    return answer.kind === "ok" ? answer.value : null;
  };
  return (
    <Show when={sight()}>
      {(result) => (
        <div class="flex flex-col gap-1" data-sight-result>
          <span class={result().visible ? "text-ok" : "text-bad"}>
            {result().visible ? "Visible" : "Blocked"}
            {result().dead_zone ? " (dead zone: hidden at the foot of high ground)" : ""}
          </span>
          <Show when={result().blockers.length > 0}>
            <div class="flex flex-wrap items-center gap-2">
              <span class="t1">Cover from</span>
              <For each={result().blockers}>
                {(index) => (
                  <Button
                    size="small"
                    onClick={() => {
                      const piece = props.page.present().pieces[index];
                      if (piece !== undefined) props.page.setSelection([piece.id]);
                    }}
                  >
                    {props.page.present().pieces[index]?.kind ?? "piece"} #{index + 1}
                  </Button>
                )}
              </For>
            </div>
          </Show>
        </div>
      )}
    </Show>
  );
}

function ClearanceControls(props: { preview: PreviewState }) {
  const preview = props.preview;
  const refusal = () => {
    const answer = preview.clearance();
    return answer.kind === "failed" ? answer.message : null;
  };
  return (
    <div class="flex flex-col gap-2" data-clearance>
      <ChipGroup
        label="Gap clearance"
        options={clearance_options}
        value={preview.clearance_mode()}
        onChange={preview.setClearanceMode}
      />
      <Show when={preview.clearance_mode() !== "off"}>
        <p class="t1">
          Red lines: gaps too narrow to pass. White: solid edges. Green and dashed red: usable and
          unusable access points. Shaded: walls no ground model crosses.
        </p>
      </Show>
      <Show when={refusal()}>{(message) => <span class="text-bad">{message()}</span>}</Show>
    </div>
  );
}
