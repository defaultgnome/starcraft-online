import { createRoot, flush } from "solid-js";
import { expect, test, vi } from "vitest";
import { emptyState } from "../editor/state";
import { MapFilesError, readMapFile, writeMapFile } from "../files";
import { createFileState } from "./file-state";
import type { EditorPage } from "./page-state";

vi.mock("../../ui/toast", () => ({ toast: vi.fn() }));
vi.mock("../files", async (original) => ({
  ...(await original<typeof import("../files")>()),
  listMapFiles: vi.fn(async () => []),
  readMapFile: vi.fn(),
  writeMapFile: vi.fn(),
}));

test("Save as onto an existing name asks, then writes against the file's etag", async () => {
  vi.stubGlobal("window", { history: { replaceState: vi.fn() } });
  const state = emptyState("Untitled", 5400, 3600);
  const page = { present: () => state, load: vi.fn(), problems: () => [] };
  vi.mocked(writeMapFile)
    .mockRejectedValueOnce(new MapFilesError("exists", 412))
    .mockResolvedValue({ etag: "new" });
  vi.mocked(readMapFile).mockResolvedValue({ text: "", etag: "current" });
  const files = createRoot(() => createFileState(page as unknown as EditorPage));

  files.saveAs("taken");
  await vi.waitFor(() => {
    flush();
    expect(files.asking()?.title).toBe("Overwrite file?");
  });
  files.answer(true);
  await vi.waitFor(() => {
    flush();
    expect(files.file()).toMatchObject({ name: "taken", etag: "new" });
  });
  expect(vi.mocked(writeMapFile).mock.calls.map((call) => call[2])).toEqual([null, "current"]);
  vi.unstubAllGlobals();
});
