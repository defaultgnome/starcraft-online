import { Badges, FactionTiles } from "./FactionsColumn";
import { Calls, Inputs, TableRows } from "./ControlsColumn";
import { Roster } from "./RosterColumn";

export function StatesSheet() {
  return (
    <>
      <div class="flex w-full flex-col gap-4.5 md:w-[580px] md:flex-none">
        <FactionTiles />
        <Badges />
      </div>
      <div class="flex w-full flex-col gap-2.5 md:w-[400px] md:flex-none">
        <Roster />
      </div>
      <div class="flex min-w-0 flex-1 basis-116 flex-col gap-9">
        <TableRows />
        <Inputs />
        <Calls />
      </div>
    </>
  );
}
