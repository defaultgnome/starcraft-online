import { For, Show } from "solid-js";
import { Icon } from "../../ui/Icon";
import { initials } from "../../ui/values";

const LOCKED = { title: "Assault Squad", sub: "Locked", tone: "st-lock", lock: true, flag: false };
const WALKER = {
  title: "Siege Walker",
  sub: "120 minerals · All factions",
  tone: "st-ok",
  lock: false,
  flag: false,
};
const DRONE = { ...WALKER, title: "Recon Drone", sub: "In your list", tone: "st-own" };
const MARSHAL = {
  ...WALKER,
  title: "Field Marshal",
  sub: "Leader · Equipped",
  tone: "st-eq",
  flag: true,
};

const ROSTER = [
  { ...LOCKED, state: "is-off" },
  { ...LOCKED, state: "" },
  { ...WALKER, state: "" },
  { ...WALKER, state: "is-hover" },
  { ...WALKER, state: "is-sel" },
  { ...DRONE, state: "" },
  { ...DRONE, state: "is-hover" },
  { ...MARSHAL, state: "" },
  { ...MARSHAL, state: "is-sel" },
];

export function Roster() {
  return (
    <>
      <div class="cap t1 mb-2 !text-[13px]">Roster rows</div>
      <For each={ROSTER}>
        {(unit) => (
          <div class={["fr row", unit.state]}>
            <span class="av hex h-[38px] w-[34px]">
              <span class="hex text-[11px]">{initials(unit.title)}</span>
            </span>
            <div class="flex flex-col leading-[1.15]">
              <span class="rt x text-[13px]">{unit.title}</span>
              <span class={["text-sm", unit.tone]}>{unit.sub}</span>
            </div>
            <Show when={unit.lock}>
              <span class="td ml-auto">
                <Icon name="lock" size={16} />
              </span>
            </Show>
            <Show when={unit.flag}>
              <Flag />
            </Show>
          </div>
        )}
      </For>
    </>
  );
}

function Flag() {
  return (
    <svg class="flag" viewBox="0 0 30 30" aria-hidden="true">
      <path
        d="M2 1H29V28Z"
        style={{ fill: "color-mix(in srgb, var(--eq) 18%, transparent)", stroke: "var(--eq)" }}
        stroke-width="1.5"
      />
      <path d="M16 9L19 12L25 6" fill="none" style={{ stroke: "var(--eq)" }} stroke-width="2" />
    </svg>
  );
}
