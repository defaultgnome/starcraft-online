import type { JSX } from "@solidjs/web";
import type { PlayerColour } from "../gen/engine";

/** A chip that toggles one choice; `choice` is a big card with room for more lines. */
export function ChipButton(props: {
  variant?: "default" | "choice";
  /** Frames the chip in a player's Colour. */
  seat?: PlayerColour | null;
  pressed: boolean;
  disabled?: boolean;
  title?: string;
  onClick: () => void;
  children: JSX.Element;
}) {
  return (
    <button
      type="button"
      data-option
      class={[
        props.variant === "choice"
          ? "fr chip !h-auto !min-h-16 min-w-44 max-w-80 !px-5 py-3 !text-lg"
          : "fr chip max-md:!h-11",
        { "is-sel": props.pressed, "by-seat": !!props.seat },
      ]}
      style={props.seat ? { "--seat": `var(--seat-${props.seat}-edge)` } : undefined}
      aria-pressed={props.pressed ? "true" : "false"}
      disabled={props.disabled}
      title={props.title}
      onClick={() => props.onClick()}
    >
      {props.children}
    </button>
  );
}
