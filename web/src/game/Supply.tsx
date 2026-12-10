import type { SideModel } from "./view-model";

/** One line: "Supply 3 / 6"; the tooltip says fielded and available. */
export function Supply(props: { side: SideModel }) {
  const fielded = () => props.side.fielded_supply;
  const available = () => props.side.available_supply;
  const total = () => {
    const [used, left] = [fielded(), available()];
    return used === null || left === null ? null : used + left;
  };
  return (
    <div
      class="fr tl flex flex-none items-baseline justify-between px-3 py-1.5 text-xs"
      title={`Fielded ${fielded() ?? "—"} · Available ${available() ?? "—"}`}
    >
      Supply
      <span class="num t0 text-sm">
        {fielded() ?? "—"}
        {total() === null ? "" : ` / ${total()}`}
      </span>
    </div>
  );
}
