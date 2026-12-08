import type { SideModel } from "./view-model";

export function Supply(props: { side: SideModel }) {
  return (
    <div class="grid grid-cols-2 gap-2">
      <div class="fr px-2.5 py-2">
        <div class="tl text-[11px]">Fielded supply</div>
        <div class="num text-xl">{props.side.fielded_supply ?? "—"}</div>
      </div>
      <div class="fr px-2.5 py-2">
        <div class="tl text-[11px]">Available supply</div>
        <div class="num text-xl">{props.side.available_supply ?? "—"}</div>
      </div>
    </div>
  );
}
