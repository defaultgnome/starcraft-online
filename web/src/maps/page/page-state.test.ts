import { flush } from "solid-js";
import { expect, test, vi } from "vitest";
import type { PointerInput } from "./interaction";
import { createEditorPage } from "./page-state";

vi.mock("../../ui/toast", () => ({ toast: vi.fn() }));
vi.mock("../../engine/load", () => ({ loadEngine: () => new Promise(() => {}) }));

const at = (x: number, y: number): PointerInput => ({
  world: { x, y },
  screen_x: 0,
  screen_y: 0,
  button: 0,
  shift: false,
  alt: false,
});

test("a drawn rectangle commits, undoes and redoes; the pointer hook can keep it", () => {
  const page = createEditorPage();
  const draw = () => {
    page.pointer("down", at(100, 100));
    page.pointer("move", at(500, 400));
    page.pointer("up", at(500, 400));
  };
  page.selectTool("rectangle");

  page.setWorldPointer(() => true);
  draw();
  expect(page.present().pieces).toHaveLength(0);
  page.setWorldPointer(null);

  draw();
  expect(page.present().pieces).toHaveLength(1);
  expect(page.scene().state).toBe(page.present());
  page.undoEdit();
  expect(page.present().pieces).toHaveLength(0);
  expect(page.can_redo()).toBe(true);
  page.redoEdit();
  expect(page.present().pieces).toHaveLength(1);

  page.load(page.present());
  flush();
  expect(page.can_undo()).toBe(false);
});
