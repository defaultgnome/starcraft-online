import { For, Show } from "solid-js";
import { Icon } from "../ui/Icon";
import { GroupHead } from "./GroupHead";
import { openUnitInfo, unitInfoOpenFor } from "./UnitInfo";
import type { SideModel, UnitModel } from "./view-model";

const group_labels = [
  ["deployed", "Deployed"],
  ["reserved", "Reserves"],
] as const;

/** How a Unit is picked from its row. */
export interface UnitPicking {
  selected?: number | null;
  onSelect?: (unit: number) => void;
  /** The Unit ringed on the board, or whose row the pointer is over. */
  hovered?: number | null;
  onHover?: (unit: number | null) => void;
}

export function UnitsView(props: UnitPicking & { groups: SideModel["groups"]; hidden: number }) {
  const hiddenIn = (key: string) => (key === "reserved" ? props.hidden : 0);
  return (
    <>
      <For each={group_labels}>
        {([key, label]) => (
          <>
            <GroupHead label={label} count={props.groups[key].length + hiddenIn(key)} />
            <For each={props.groups[key]}>
              {(unit) => (
                <UnitRow
                  unit={unit}
                  reserved={key === "reserved"}
                  selected={props.selected === unit.id}
                  onSelect={props.onSelect}
                  hovered={props.hovered === unit.id}
                  onHover={props.onHover}
                />
              )}
            </For>
            <Show when={hiddenIn(key) > 0}>
              <p class="tl m-0 px-3 py-1.5 text-xs">{props.hidden} hidden (Closed Lists)</p>
            </Show>
          </>
        )}
      </For>
      {/* Collapsed: a destroyed Unit is only there to look up. */}
      <details class="flex flex-none flex-col gap-2">
        <summary class="cap t1 flex cursor-pointer justify-between px-0.5 pt-1.5 pb-0.5">
          Destroyed <span class="tl">{props.groups.destroyed.length}</span>
        </summary>
        <For each={props.groups.destroyed}>{(unit) => <UnitRow unit={unit} />}</For>
      </details>
    </>
  );
}

/** One line: state dot, name, Models, SP, ⓘ. */
export function UnitRow(props: {
  unit: UnitModel;
  reserved?: boolean;
  selected?: boolean;
  onSelect?: (unit: number) => void;
  hovered?: boolean;
  onHover?: (unit: number | null) => void;
}) {
  let info: HTMLButtonElement | undefined;
  const state_words = () => {
    if (props.unit.state === "off") return "Destroyed";
    if (props.unit.state === "active") return "Named by the Reaction Window";
    if (props.unit.activated) return "Activated";
    return props.reserved ? "In Reserves" : "On the battlefield";
  };
  const dot = () => {
    if (props.unit.state === "active") return "st-eq bg-current ring-2 ring-current ring-offset-1";
    // Activated reads as spent: a hollow dot with a tick.
    if (props.unit.activated) return "border-e1 border";
    return props.unit.state === "off" || props.reserved ? "border-e1 border" : "bg-ehi";
  };
  return (
    <div
      class={[
        "fr relative flex flex-none items-center gap-1.5 px-3 py-1.5",
        {
          "is-act": props.unit.state === "active" || props.selected === true,
          "is-off": props.unit.state === "off",
          "is-hover": props.hovered === true,
          "opacity-60": props.unit.activated && props.unit.state !== "off",
        },
      ]}
      onPointerEnter={(event) => event.pointerType === "mouse" && props.onHover?.(props.unit.id)}
      onPointerLeave={(event) => event.pointerType === "mouse" && props.onHover?.(null)}
      onFocusIn={() => props.onHover?.(props.unit.id)}
      onFocusOut={() => props.onHover?.(null)}
    >
      <span
        class={["size-2 flex-none rounded-full", dot()]}
        role="img"
        aria-label={state_words()}
        title={state_words()}
      />
      <Show
        when={props.onSelect}
        fallback={
          <span class="rt x min-w-0 flex-1 truncate text-xs" title={props.unit.name}>
            {props.unit.name}
          </span>
        }
      >
        {(select) => (
          // The pseudo-element makes the whole row the button's target.
          <button
            type="button"
            class={[
              "rt x min-w-0 flex-1 truncate text-left text-xs",
              "after:absolute after:inset-0",
            ]}
            aria-pressed={props.selected === true ? "true" : "false"}
            title={props.unit.name}
            onClick={() => select()(props.unit.id)}
          >
            {props.unit.name}
          </button>
        )}
      </Show>
      <span
        class={[
          "flex items-center gap-1 text-xs font-semibold",
          props.unit.models_alive < props.unit.models_max ? "st-eq" : "tl",
        ]}
      >
        <Icon name="models" size={13} />
        <span class="sr-only">Models remaining of full strength: </span>
        {props.unit.models_alive}/{props.unit.models_max}
      </span>
      <span class="num border-e1 border px-1.5 py-px text-xs" title="Supply">
        {supplyText(props.unit)}
        <span class="sr-only"> Supply</span>
      </span>
      <button
        ref={(element) => {
          info = element;
        }}
        type="button"
        class="fr ib relative z-10 flex-none !size-6 max-md:!size-11"
        aria-label={`${props.unit.name} info`}
        aria-haspopup="dialog"
        aria-expanded={unitInfoOpenFor(info) ? "true" : "false"}
        title="Unit info"
        onClick={(event) => openUnitInfo(props.unit, event.currentTarget)}
      >
        <Icon name="info" size={14} />
      </button>
    </div>
  );
}

const unknown = "—";

function supplyText(unit: UnitModel): string {
  return unit.supply === null ? unknown : String(unit.supply);
}
