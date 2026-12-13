import { describe, expect, it } from "vitest";
import { accessPointEdge } from "../editor/access";
import { piece, rect, seedState, stateWith } from "../editor/test-helpers";
import { type EditorState, piece_props_default } from "../editor/state";
import {
  actionForKey,
  keyPolicy,
  modifiers,
  cancelGesture,
  closePolygon,
  type Context,
  type Gesture,
  type PointerInput,
  pointerDown,
  pointerMove,
  pointerUp,
  previewResult,
  previewState,
  pruneAccessSelection,
  pruneSelection,
  removeLastVertex,
  type Step,
  type Tool,
  spaceStartsPan,
} from "./interaction";

const idle: Gesture = { kind: "idle" };

function input(x: number, y: number, extra: Partial<PointerInput> = {}): PointerInput {
  return {
    world: { x, y },
    screen_x: x / 10,
    screen_y: y / 10,
    button: 0,
    shift: false,
    alt: false,
    ...extra,
  };
}

function context(tool: Tool, state: EditorState, selection: number[] = []): Context {
  return {
    state,
    selection,
    tool,
    grid: 50,
    props: { kind: "platform", size: 2 },
    units_per_px: 10,
    access_selected: null,
  };
}

/** Plays a drag and returns the last step. */
function drag(ctx: Context, from: PointerInput, via: PointerInput[], to: PointerInput): Step {
  let step = pointerDown(ctx, idle, from);
  for (const move of via) step = pointerMove(ctx, step.gesture, move);
  return pointerUp(ctx, pointerMove(ctx, step.gesture, to).gesture, to);
}

function clickPolygon(ctx: Context, corners: [number, number][]): Gesture {
  let gesture: Gesture = idle;
  for (const [x, y] of corners) {
    gesture = pointerUp(ctx, pointerDown(ctx, gesture, input(x, y)).gesture, input(x, y)).gesture;
  }
  return gesture;
}

describe("polygon tool", () => {
  const ctx = context("polygon", stateWith([]));

  it("snaps clicks and closing commits one piece and selects it", () => {
    const gesture = clickPolygon(ctx, [
      [1010, 990],
      [2000, 1000],
      [2000, 2000],
    ]);
    expect(gesture).toMatchObject({ kind: "polygon" });
    const step = closePolygon(ctx, gesture);
    expect(step.commit?.pieces).toHaveLength(1);
    expect(step.commit?.pieces[0]?.footprint[0]).toEqual({ x: 1000, y: 1000 });
    expect(step.selection).toEqual([0]);
    expect(step.gesture).toEqual(idle);
  });

  it("closes by clicking the first vertex, on release and not on press", () => {
    const gesture = clickPolygon(ctx, [
      [1000, 1000],
      [2000, 1000],
      [2000, 2000],
    ]);
    const down = pointerDown(ctx, gesture, input(1020, 1010));
    expect(down.commit).toBeUndefined();
    expect(down.gesture).toEqual(gesture);
    const up = pointerUp(ctx, down.gesture, input(1020, 1010));
    expect(up.commit?.pieces).toHaveLength(1);
    expect(up.selection).toEqual([0]);
  });

  it("an L makes two pieces in one group", () => {
    const gesture = clickPolygon(ctx, [
      [0, 0],
      [2000, 0],
      [2000, 1000],
      [1000, 1000],
      [1000, 3000],
      [0, 3000],
    ]);
    const step = closePolygon(ctx, gesture);
    expect(step.commit?.pieces).toHaveLength(2);
    expect(new Set(step.commit?.pieces.map((p) => p.group)).size).toBe(1);
    expect(step.commit?.pieces[0]?.group).not.toBeNull();
  });

  it("Escape cancels without a commit and Backspace drops the last vertex", () => {
    const gesture = clickPolygon(ctx, [
      [1000, 1000],
      [2000, 1000],
      [2000, 2000],
    ]);
    expect(cancelGesture(gesture)).toEqual({ gesture: idle });
    const fewer = removeLastVertex(gesture);
    expect(fewer.gesture).toMatchObject({ kind: "polygon" });
    if (fewer.gesture.kind === "polygon") expect(fewer.gesture.points).toHaveLength(2);
  });

  it("keeps the outline and says why when it cannot close", () => {
    const gesture = clickPolygon(ctx, [
      [1000, 1000],
      [2000, 2000],
      [2000, 1000],
      [1000, 2000],
    ]);
    const step = closePolygon(ctx, gesture);
    expect(step.commit).toBeUndefined();
    expect(step.refused).toBe("Edges cross");
    expect(step.gesture).toEqual(gesture);
  });

  it("snaps to a neighbouring vertex before the grid", () => {
    const neighbours = context("polygon", stateWith([piece(0, rect(1010, 1010, 2010, 2010))]));
    const down = pointerDown(neighbours, idle, input(1030, 1030));
    expect(down.gesture).toMatchObject({ kind: "polygon", points: [{ x: 1010, y: 1010 }] });
  });
});

describe("rectangle tool", () => {
  const ctx = context("rectangle", stateWith([]));

  it("drag corner to corner adds a rectangle", () => {
    const step = drag(ctx, input(100, 100), [input(300, 200)], input(500, 400));
    expect(step.commit?.pieces[0]?.footprint).toHaveLength(4);
    expect(step.selection).toEqual([0]);
  });

  it("ignores a zero-area drag", () => {
    const step = drag(ctx, input(100, 100), [], input(100, 120));
    expect(step.commit).toBeUndefined();
    expect(step.refused).toBeUndefined();
    expect(step.gesture).toEqual(idle);
  });
});

describe("select tool", () => {
  const state = seedState();

  it("selects a piece and its stacked child stays separate", () => {
    const step = pointerDown(context("select", state), idle, input(2700, 1800));
    expect(step.selection).toEqual([0]);
    expect(step.gesture).toMatchObject({ kind: "move", ids: [0] });
  });

  it("clicking empty space clears the selection", () => {
    const step = pointerDown(context("select", state, [0]), idle, input(4500, 3000));
    expect(step.selection).toEqual([]);
    expect(step.gesture).toEqual(idle);
  });

  it("selects the whole group, Alt selects one part, Shift toggles", () => {
    const grouped = stateWith([
      piece(0, rect(0, 0, 500, 500), { group: 0 }),
      piece(1, rect(500, 0, 1000, 500), { group: 0 }),
    ]);
    const plain = pointerDown(context("select", grouped), idle, input(250, 250));
    expect(plain.selection).toEqual([0, 1]);
    const alt = pointerDown(context("select", grouped), idle, input(250, 250, { alt: true }));
    expect(alt.selection).toEqual([0]);
    const off = pointerDown(
      context("select", grouped, [0, 1]),
      idle,
      input(250, 250, { shift: true }),
    );
    expect(off.selection).toEqual([]);
    expect(off.gesture).toEqual(idle);
    const on = pointerDown(context("select", grouped, [0]), idle, input(750, 250, { shift: true }));
    expect(on.selection).toEqual([0, 1]);
  });

  it("releasing without a drag narrows a multi-selection to the pressed piece", () => {
    const two = stateWith([piece(0, rect(0, 0, 500, 500)), piece(1, rect(1000, 0, 1500, 500))]);
    const ctx = context("select", two, [0, 1]);
    const down = pointerDown(ctx, idle, input(250, 250));
    expect(down.selection).toEqual([0, 1]);
    const up = pointerUp(ctx, down.gesture, input(250, 250));
    expect(up.selection).toEqual([0]);
    expect(up.commit).toBeUndefined();
    // A real drag keeps the whole selection.
    const moved = pointerMove(ctx, down.gesture, input(450, 250));
    expect(pointerUp(ctx, moved.gesture, input(450, 250)).selection).toBeUndefined();
  });

  it("Shift-click on empty space keeps the selection", () => {
    const step = pointerDown(
      context("select", state, [0]),
      idle,
      input(4500, 3000, { shift: true }),
    );
    expect(step.selection).toBeUndefined();
    expect(step.gesture).toEqual(idle);
  });

  it("a click without movement commits nothing", () => {
    const ctx = context("select", state);
    const step = drag(ctx, input(2700, 1800), [], input(2700, 1800));
    expect(step.commit).toBeUndefined();
  });

  it("move delta snaps to the grid", () => {
    const ctx = context("select", state);
    const down = pointerDown(ctx, idle, input(2700, 1800));
    const moving = pointerMove(ctx, down.gesture, input(2910, 1830));
    expect(moving.gesture).toMatchObject({ kind: "move", delta: { x: 200, y: 50 } });
    const up = pointerUp(ctx, moving.gesture, input(2910, 1830));
    expect(up.commit?.pieces[0]?.footprint[0]).toEqual({ x: 2600, y: 1550 });
    expect(
      previewState({ ...ctx, selection: [0] }, moving.gesture).pieces[0]?.footprint[0],
    ).toEqual({ x: 2600, y: 1550 });
  });

  it("dragging a handle of a selected piece moves a vertex; a concave result is refused", () => {
    const ctx = context("select", state, [0]);
    const down = pointerDown(ctx, idle, input(3000, 1500));
    expect(down.gesture).toMatchObject({ kind: "vertex", id: 0, index: 1 });
    const good = pointerUp(
      ctx,
      pointerMove(ctx, down.gesture, input(3200, 1500)).gesture,
      input(3200, 1500),
    );
    expect(good.commit?.pieces[0]?.footprint[1]).toEqual({ x: 3200, y: 1500 });
    const inward = pointerMove(ctx, down.gesture, input(2500, 1900));
    const bad = pointerUp(ctx, inward.gesture, input(2500, 1900));
    expect(bad.commit).toBeUndefined();
    expect(bad.refused).toBeDefined();
    expect(previewResult(ctx, inward.gesture)?.ok).toBe(false);
    expect(previewState(ctx, inward.gesture)).toBe(state);
  });

  it("middle button pans and reports the pixel delta", () => {
    const ctx = context("select", state);
    const down = pointerDown(ctx, idle, input(0, 0, { button: 1, screen_x: 10, screen_y: 10 }));
    expect(down.gesture).toEqual({ kind: "pan", last_x: 10, last_y: 10 });
    const moved = pointerMove(ctx, down.gesture, input(0, 0, { screen_x: 25, screen_y: 4 }));
    expect(moved.pan).toEqual({ dx: 15, dy: -6 });
    expect(moved.gesture).toEqual({ kind: "pan", last_x: 25, last_y: 4 });
    expect(pointerUp(ctx, moved.gesture, input(0, 0)).gesture).toEqual(idle);
  });
});

describe("rotate tool", () => {
  const state = stateWith([piece(0, rect(1000, 1000, 2000, 2000))]);

  it("snaps the angle to 15 degrees", () => {
    const ctx = context("rotate", state, [0]);
    const down = pointerDown(ctx, idle, input(2500, 1500));
    expect(down.gesture).toMatchObject({ kind: "rotate", center: { x: 1500, y: 1500 } });
    // 1000 right of centre, 270 down: about 15.1 degrees.
    const moved = pointerMove(ctx, down.gesture, input(2500, 1770));
    expect(moved.gesture).toMatchObject({ kind: "rotate", degrees: 15 });
  });

  it("a 90 degree turn commits a quarter turn; Shift snaps to 90", () => {
    const ctx = context("rotate", state, [0]);
    const step = drag(ctx, input(2500, 1500), [], input(1500, 2500));
    expect(step.commit?.pieces[0]?.footprint[0]).toEqual({ x: 2000, y: 1000 });
    const shifted = pointerMove(
      ctx,
      pointerDown(ctx, idle, input(2500, 1500)).gesture,
      input(1700, 2500, { shift: true }),
    );
    expect(shifted.gesture).toMatchObject({ degrees: 90 });
  });

  it("does nothing without a selection", () => {
    const step = pointerDown(context("rotate", state), idle, input(2500, 1500));
    expect(step.gesture).toEqual(idle);
    expect(step.refused).toBeDefined();
  });
});

describe("access tool", () => {
  const state = seedState();

  it("a drag along a platform edge yields an on-edge segment", () => {
    const ctx = context("access", state, [1]);
    const step = drag(ctx, input(1000, 1490), [], input(1400, 1495));
    expect(step.commit).toBeDefined();
    const added = step.commit?.pieces[1]?.access_points.at(-1);
    expect(added).toBeDefined();
    if (added)
      expect(accessPointEdge(step.commit?.pieces[1]?.footprint ?? [], added)).not.toBeNull();
  });

  it("a click on an existing access point selects it", () => {
    const step = pointerDown(context("access", state, [1]), idle, input(600, 1050));
    expect(step.access_selected).toEqual({ id: 1, index: 0 });
    expect(step.gesture).toEqual(idle);
    expect(step.refused).toBeUndefined();
  });

  it("a press elsewhere clears the selected access point", () => {
    const step = pointerDown(context("access", state, [1]), idle, input(1200, 1000));
    expect(step.access_selected).toBeNull();
  });

  it("refuses a wall and a missing selection", () => {
    expect(
      pointerDown(context("access", state, [0]), idle, input(2400, 1800)).refused,
    ).toBeDefined();
    expect(pointerDown(context("access", state), idle, input(600, 1000)).refused).toBeDefined();
  });

  it("presses away from every edge start nothing", () => {
    const step = pointerDown(context("access", state, [1]), idle, input(1200, 1000));
    expect(step.gesture).toEqual(idle);
  });
});

describe("actionForKey", () => {
  const press = (
    key: string,
    extra: Partial<{ ctrl: boolean; shift: boolean; in_input: boolean }> = {},
  ) => actionForKey({ key, ctrl: false, shift: false, in_input: false, ...extra });

  it("maps tools, editing and history keys", () => {
    expect(press("v")).toBe("tool_select");
    expect(press("p")).toBe("tool_polygon");
    expect(press("b")).toBe("tool_rectangle");
    expect(press("o")).toBe("tool_rotate");
    expect(press("a")).toBe("tool_access");
    expect(press("r")).toBe("rotate_cw");
    expect(press("R", { shift: true })).toBe("rotate_ccw");
    expect(press("Delete")).toBe("delete");
    expect(press("Backspace")).toBe("remove_last_vertex");
    expect(press("Enter")).toBe("close_polygon");
    expect(press("Escape")).toBe("cancel");
    expect(press("z", { ctrl: true })).toBe("undo");
    expect(press("Z", { ctrl: true, shift: true })).toBe("redo");
    expect(press("y", { ctrl: true })).toBe("redo");
    expect(press("s", { ctrl: true })).toBe("save");
  });

  it("ignores typing, unknown keys and other Ctrl combinations", () => {
    expect(press("v", { in_input: true })).toBeNull();
    expect(press("z", { ctrl: true, in_input: true })).toBeNull();
    expect(press("q")).toBeNull();
    expect(press("r", { ctrl: true })).toBeNull();
  });
});

describe("pruneAccessSelection", () => {
  it("keeps a live access point and drops stale ones", () => {
    const state = seedState();
    expect(pruneAccessSelection(state, { id: 1, index: 0 })).toEqual({ id: 1, index: 0 });
    expect(pruneAccessSelection(state, { id: 1, index: 1 })).toBeNull();
    expect(pruneAccessSelection(state, { id: 9, index: 0 })).toBeNull();
    expect(pruneAccessSelection(state, null)).toBeNull();
  });
});

describe("pruneSelection", () => {
  it("drops ids that name no piece", () => {
    expect(pruneSelection(seedState(), [0, 7, 2])).toEqual([0, 2]);
  });
});

describe("refusals never alter the input state", () => {
  it("keeps the state reference on a refused commit", () => {
    const state = stateWith([piece(0, rect(1000, 1000, 2000, 2000))]);
    const ctx = context("select", state, [0]);
    // Dragging one corner across the piece would dent it.
    const step = drag(ctx, input(1000, 1000), [], input(1800, 1800));
    expect(step.commit).toBeUndefined();
    expect(step.refused).toBeDefined();
    expect(step.gesture).toEqual(idle);
    expect(ctx.state).toBe(state);
  });
});

describe("keyPolicy", () => {
  const base = {
    key: "Delete",
    ctrl: false,
    shift: false,
    alt: false,
    meta: false,
    repeat: false,
    in_input: false,
    on_board: true,
    dialog_open: false,
  };
  it("runs a plain key on the board", () => {
    expect(keyPolicy(base)).toBe("delete");
  });
  it("yields to open dialogs and Alt or Meta chords", () => {
    expect(keyPolicy({ ...base, dialog_open: true })).toBeNull();
    expect(keyPolicy({ ...base, alt: true })).toBeNull();
    expect(keyPolicy({ ...base, meta: true })).toBeNull();
  });
  it("keeps plain keys for a focused control but lets save, undo and redo through", () => {
    expect(keyPolicy({ ...base, on_board: false })).toBeNull();
    expect(keyPolicy({ ...base, key: "z", ctrl: true, on_board: false })).toBe("undo");
    expect(keyPolicy({ ...base, key: "y", ctrl: true, on_board: false })).toBe("redo");
    expect(
      keyPolicy({
        ...base,
        key: "s",
        ctrl: true,
        on_board: false,
        in_input: true,
      }),
    ).toBe("save");
  });
  it("blocks repeats of destructive actions", () => {
    expect(keyPolicy({ ...base, repeat: true })).toBeNull();
    expect(keyPolicy({ ...base, key: "z", ctrl: true, repeat: true })).toBeNull();
  });
});

describe("space to pan", () => {
  const press = {
    held: false,
    canvas_focused: false,
    canvas_hovered: false,
    nothing_focused: true,
  };

  it("takes Space from the page on the focused or hovered canvas", () => {
    expect(spaceStartsPan({ ...press, canvas_focused: true, nothing_focused: false })).toBe(true);
    expect(spaceStartsPan({ ...press, canvas_hovered: true })).toBe(true);
  });

  it("keeps a held Space after the pointer leaves, so key repeats do not scroll", () => {
    expect(spaceStartsPan({ ...press, held: true })).toBe(true);
  });

  it("leaves Space to the page or to a focused control", () => {
    expect(spaceStartsPan(press)).toBe(false);
    expect(spaceStartsPan({ ...press, canvas_hovered: true, nothing_focused: false })).toBe(false);
  });
});

describe("modifiers", () => {
  it("makes Cmd the shortcut key on a Mac only", () => {
    expect(modifiers({ ctrlKey: false, metaKey: true }, true)).toEqual({ ctrl: true, meta: false });
    expect(modifiers({ ctrlKey: false, metaKey: true }, false)).toEqual({
      ctrl: false,
      meta: true,
    });
    expect(modifiers({ ctrlKey: true, metaKey: false }, false)).toEqual({
      ctrl: true,
      meta: false,
    });
  });
});

describe("drawing a wall", () => {
  const ctx = (tool: Tool): Context => ({
    ...context(tool, stateWith([])),
    props: piece_props_default,
  });
  const wall = [rect(1000, 1000, 2000, 1025)];

  it.each(["polygon", "rectangle"] as const)("takes two clicks with the %s tool", (tool) => {
    const first = drag(ctx(tool), input(1000, 1000), [], input(1000, 1000));
    expect(first.commit).toBeUndefined();
    const hover = pointerMove(ctx(tool), first.gesture, input(2000, 1000));
    expect(hover.gesture).toMatchObject({ kind: "wall", to: { x: 2000, y: 1000 } });
    const down = pointerDown(ctx(tool), hover.gesture, input(2000, 1000));
    const up = pointerUp(ctx(tool), down.gesture, input(2000, 1000));
    expect(up.commit?.pieces.map((p) => p.footprint)).toEqual(wall);
    expect(up.commit?.pieces[0]?.kind).toBe("wall");
    expect(up.selection).toEqual([0]);
    expect(up.gesture).toEqual(idle);
  });

  it("also takes one drag", () => {
    const step = drag(ctx("rectangle"), input(1000, 1000), [], input(2000, 1000));
    expect(step.commit?.pieces.map((p) => p.footprint)).toEqual(wall);
  });

  it("Backspace or Escape drops the first point", () => {
    const first = drag(ctx("polygon"), input(1000, 1000), [], input(1000, 1000));
    expect(removeLastVertex(first.gesture).gesture).toEqual(idle);
    expect(cancelGesture(first.gesture).gesture).toEqual(idle);
  });
});

describe("moving out of the battlefield", () => {
  // The battlefield is 5400 x 3600; the piece spans 1000..2000.
  const state = stateWith([piece(0, rect(1000, 1000, 2000, 2000))]);
  const ctx = context("select", state, [0]);

  it.each([
    ["past the left and top", input(-900, -900), rect(0, 0, 1000, 1000)],
    ["past the right", input(9000, 1500), rect(4400, 1000, 5400, 2000)],
    ["past the bottom", input(1500, 9000), rect(1000, 2600, 2000, 3600)],
  ])("%s stops at the edge nearest the cursor", (_, to, footprint) => {
    const step = drag(ctx, input(1500, 1500), [], to);
    expect(step.refused).toBeUndefined();
    expect(step.commit?.pieces[0]?.footprint).toEqual(footprint);
  });

  it("stops the whole selection together", () => {
    const two = stateWith([
      piece(0, rect(1000, 1000, 2000, 2000)),
      piece(1, rect(3000, 1000, 4000, 2000)),
    ]);
    const step = drag(context("select", two, [0, 1]), input(1500, 1500), [], input(9000, 1500));
    expect(step.commit?.pieces.map((p) => p.footprint[0]?.x)).toEqual([2400, 4400]);
  });
});
