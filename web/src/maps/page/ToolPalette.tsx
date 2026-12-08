// Tool choice, rotate and delete buttons, grid step, and the kind and size of new pieces.
import { terrain_kinds } from "../schema";
import { Button } from "../../ui/Button";
import { ChipGroup } from "../../ui/ChipGroup";
import { effective_size_max } from "../limits";
import { CommitNumber } from "./Field";
import type { Tool } from "./interaction";
import type { EditorPage } from "./page-state";

const tools: { value: Tool; label: string }[] = [
  { value: "select", label: "Select (V)" },
  { value: "polygon", label: "Polygon (P)" },
  { value: "rectangle", label: "Rectangle (B)" },
  { value: "rotate", label: "Rotate (O)" },
  { value: "access", label: "Access (A)" },
];

const grids = [
  { value: "25", label: '0.25"' },
  { value: "50", label: '0.5"' },
  { value: "100", label: '1"' },
];

const kinds = terrain_kinds.map((kind) => ({ value: kind, label: kind }));

export function ToolPalette(props: { page: EditorPage }) {
  const page = props.page;
  const none_selected = () => page.selection().length === 0;
  return (
    <div class="flex flex-wrap items-end gap-x-6 gap-y-3">
      <ChipGroup
        label="Tool"
        options={tools}
        value={page.tool()}
        onChange={(tool) => page.selectTool(tool)}
      />
      <div class="flex flex-wrap gap-2">
        <Button size="small" disabled={none_selected()} onClick={() => page.rotateSelection(-1)}>
          Rotate -90 (Shift+R)
        </Button>
        <Button size="small" disabled={none_selected()} onClick={() => page.rotateSelection(1)}>
          Rotate +90 (R)
        </Button>
        <Button
          size="small"
          color="danger"
          disabled={none_selected()}
          onClick={() => page.deleteSelection()}
        >
          Delete (Del)
        </Button>
      </div>
      <ChipGroup
        label="Grid"
        options={grids}
        value={String(page.grid())}
        onChange={(value) => page.setGrid(Number(value))}
      />
      <ChipGroup
        label="New piece"
        options={kinds}
        value={page.props().kind}
        onChange={(kind) => page.setProps((current) => ({ ...current, kind }))}
      />
      <div class="w-28">
        <CommitNumber
          label="New piece size"
          value={page.props().size}
          min={0}
          max={effective_size_max}
          step={1}
          disabled={page.props().kind === "grass"}
          onCommit={(size) => {
            if (Number.isInteger(size) && size >= 0 && size <= effective_size_max) {
              page.setProps((current) => ({ ...current, size }));
            }
          }}
        />
      </div>
    </div>
  );
}
