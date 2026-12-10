import type { JSX } from "@solidjs/web";

/** A chip that toggles one choice; `detail` is tall enough for a second line. */
export function ChipButton(props: {
  variant?: "default" | "detail";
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
        props.variant === "detail"
          ? "fr chip !h-auto !min-h-11 max-w-72 py-1.5 text-left"
          : "fr chip max-md:!h-11",
        { "is-sel": props.pressed },
      ]}
      aria-pressed={props.pressed ? "true" : "false"}
      disabled={props.disabled}
      title={props.title}
      onClick={() => props.onClick()}
    >
      {props.children}
    </button>
  );
}
