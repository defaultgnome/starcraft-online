// Right-hand panel: the battlefield when nothing is selected, else the selected pieces.
import { byId } from "../../data/ids";
import { For, Show } from "solid-js";
import { Button } from "../../ui/Button";
import { ChipGroup } from "../../ui/ChipGroup";
import { Panel } from "../../ui/Panel";
import { toast } from "../../ui/toast";
import { at } from "../editor/assert";
import {
  groupPieces,
  removeAccessPoint,
  setBattlefield,
  setPieceProps,
  ungroupPieces,
} from "../editor/ops";
import { canStackOn, effectiveSize } from "../editor/stack";
import {
  type EditorState,
  type Piece,
  type PieceId,
  battlefield_presets,
  pieceNumber,
} from "../editor/state";
import { isMapArtName, uploadMapArt } from "../files";
import { battlefield_side_max, effective_size_max, units_per_inch } from "../limits";
import { type Point, type TerrainKind, terrain_kinds } from "../schema";
import { forgetArt } from "./art-images";
import { CommitArea, CommitNumber, CommitText } from "./Field";
import type { EditorPage } from "./page-state";

type SizeChoice = "standard" | "skirmish" | "custom";

const kinds = terrain_kinds.map((kind) => ({ value: kind, label: kind }));
const size_choices: { value: SizeChoice; label: string }[] = [
  { value: "standard", label: "Standard" },
  { value: "skirmish", label: "Skirmish" },
  { value: "custom", label: "Custom" },
];

export function PropertyPanel(props: { page: EditorPage }) {
  const page = props.page;
  const chosen = () => page.selection().flatMap((id) => pieceOf(page.present(), id));
  return (
    <Panel head={<h2 class="h2">{chosen().length === 0 ? "Battlefield" : "Selection"}</h2>}>
      <div class="flex flex-col gap-4 p-4">
        <Show when={chosen().length > 0} fallback={<BattlefieldFields page={page} />}>
          <PieceFields page={page} pieces={chosen()} />
        </Show>
      </div>
    </Panel>
  );
}

function pieceOf(state: EditorState, id: PieceId): Piece[] {
  const piece = byId(state.pieces, id);
  return piece === undefined ? [] : [piece];
}

function inches(units: number): number {
  return units / units_per_inch;
}

function toUnits(value: number): number {
  return Math.round(value * units_per_inch) + 0;
}

function BattlefieldFields(props: { page: EditorPage }) {
  const page = props.page;
  const state = () => page.present();
  const size_choice = (): SizeChoice =>
    battlefield_presets.find((p) => p.width === state().width && p.height === state().height)?.id ??
    "custom";
  const edit = (patch: Parameters<typeof setBattlefield>[1]) =>
    page.applyOp(setBattlefield(state(), patch));
  return (
    <>
      <CommitText label="Name" value={state().name} onCommit={(name) => edit({ name })} />
      <ChipGroup
        label="Size"
        options={size_choices}
        value={size_choice()}
        onChange={(choice) => {
          const preset = byId(battlefield_presets, choice);
          if (preset !== undefined) edit({ width: preset.width, height: preset.height });
        }}
      />
      <div class="grid grid-cols-2 gap-3">
        <CommitNumber
          label="Width (in)"
          value={inches(state().width)}
          step={0.25}
          min={0.25}
          max={battlefield_side_max / 100}
          onCommit={(value) => edit({ width: toUnits(value) })}
        />
        <CommitNumber
          label="Height (in)"
          value={inches(state().height)}
          step={0.25}
          min={0.25}
          max={battlefield_side_max / 100}
          onCommit={(value) => edit({ height: toUnits(value) })}
        />
      </div>
      <ArtField label="Background" value={state().art} target={() => (art) => edit({ art })} />
      <p class="t1 text-[13px]">Pieces: {state().pieces.length}. Click a piece to edit it.</p>
    </>
  );
}

function PieceFields(props: { page: EditorPage; pieces: Piece[] }) {
  const page = props.page;
  const ids = () => props.pieces.map((piece) => piece.id);
  const first = () => at(props.pieces, 0);
  const patch = (change: Parameters<typeof setPieceProps>[2]) =>
    page.applyOp(setPieceProps(page.present(), ids(), change));
  const single = () => props.pieces.length === 1;
  const setArtOf = (chosen: PieceId[]) => (art: string | null) =>
    page.applyOp(setPieceProps(page.present(), chosen, { art }));
  return (
    <>
      <p class="t1 text-[13px]">
        {single()
          ? `Piece ${pieceNumber(page.present(), first().id)}`
          : `${props.pieces.length} pieces`}
        <Show when={single()}> · effective size {effectiveSize(page.present(), first().id)}</Show>
      </p>
      <div class="overflow-x-auto">
        <ChipGroup
          label="Kind"
          options={kinds}
          value={first().kind}
          onChange={(kind: TerrainKind) => patch({ kind })}
        />
      </div>
      <CommitNumber
        label="Size"
        value={first().size}
        min={0}
        max={effective_size_max}
        step={1}
        disabled={first().kind === "grass"}
        onCommit={(size) => patch({ size })}
      />
      <Show when={single()}>
        <StackSelect page={page} piece={first()} />
      </Show>
      <GroupButtons page={page} ids={ids()} grouped={first().group !== null} />
      <ArtField label="Texture" value={first().art} target={() => setArtOf(ids())} />
      <Show when={single()}>
        <CommitArea
          label="Comment"
          value={first().comment.join("\n")}
          onCommit={(text) => patch({ comment: text === "" ? [] : text.split("\n") })}
        />
        <Show when={first().kind === "ramp" || first().access_points.length > 0}>
          <AccessPointList page={page} piece={first()} />
        </Show>
      </Show>
    </>
  );
}

/** A picture name in `data/maps/art/`: typed, or set by uploading a file there. */
function ArtField(props: {
  label: string;
  value: string | null;
  /** The setter for what is chosen now; an upload takes it before it starts. */
  target: () => (art: string | null) => void;
}) {
  const upload = async (file: File) => {
    const set = props.target();
    try {
      const name = await uploadMapArt(file);
      forgetArt(name);
      set(name);
    } catch (cause) {
      toast(`Cannot upload: ${cause instanceof Error ? cause.message : String(cause)}`, "error");
    }
  };
  return (
    <div class="flex flex-col gap-1">
      <CommitText
        label={props.label}
        value={props.value ?? ""}
        onCommit={(art) => {
          if (art === "" || isMapArtName(art)) props.target()(art === "" ? null : art);
          else toast(`"${art}" is not a picture name like rock_2.png (.png, .jpg, .webp)`, "error");
        }}
      />
      <input
        type="file"
        accept=".png,.jpg,.jpeg,.webp"
        aria-label={`Upload ${props.label.toLowerCase()}`}
        class="t1 text-[13px]"
        onChange={(event) => {
          const file = event.currentTarget.files?.[0];
          event.currentTarget.value = "";
          if (file !== undefined) void upload(file);
        }}
      />
      <p class="t1 text-[13px]">
        A .png, .jpg or .webp, saved to data/maps/art/. Empty the name to remove it.
      </p>
    </div>
  );
}

function StackSelect(props: { page: EditorPage; piece: Piece }) {
  const page = props.page;
  const options = () =>
    page
      .present()
      .pieces.filter((other) => other.id !== props.piece.id)
      .filter((other) => canStackOn(page.present(), props.piece.id, other.id));
  return (
    <label class="flex flex-col gap-1">
      <span class="cap t1">Stacked on</span>
      <select
        class="inp text-t0 outline-none"
        value={props.piece.on === null ? "" : String(props.piece.on)}
        onChange={(event) => {
          const value = event.currentTarget.value;
          const on = value === "" ? null : Number(value);
          page.applyOp(setPieceProps(page.present(), [props.piece.id], { on }));
          event.currentTarget.value = props.piece.on === null ? "" : String(props.piece.on);
        }}
      >
        <option class="bg-bg1" value="">
          None
        </option>
        <For each={options()}>
          {(other) => (
            <option class="bg-bg1" value={String(other.id)}>
              #{pieceNumber(page.present(), other.id)} {other.kind} size {other.size}
            </option>
          )}
        </For>
      </select>
    </label>
  );
}

function GroupButtons(props: { page: EditorPage; ids: PieceId[]; grouped: boolean }) {
  const page = props.page;
  return (
    <div class="flex flex-wrap items-center gap-2">
      <span class="cap t1">Group</span>
      <Button
        size="small"
        disabled={props.ids.length < 2}
        onClick={() => page.applyOp(groupPieces(page.present(), props.ids))}
      >
        Group
      </Button>
      <Button
        size="small"
        disabled={!props.grouped}
        onClick={() => page.applyOp(ungroupPieces(page.present(), props.ids))}
      >
        Ungroup
      </Button>
    </div>
  );
}

function AccessPointList(props: { page: EditorPage; piece: Piece }) {
  const page = props.page;
  const label = (p: Point) => `(${inches(p.x)}, ${inches(p.y)})`;
  return (
    <div class="flex flex-col gap-2">
      <span class="cap t1">Access points ({props.piece.access_points.length})</span>
      <For each={props.piece.access_points}>
        {(access, index) => (
          <div class="flex items-center justify-between gap-2 text-[13px]">
            <span>
              {label(access.a)} to {label(access.b)}
            </span>
            <Button
              size="small"
              color="danger"
              onClick={() =>
                page.applyOp(removeAccessPoint(page.present(), props.piece.id, index()))
              }
            >
              Remove
            </Button>
          </div>
        )}
      </For>
    </div>
  );
}
