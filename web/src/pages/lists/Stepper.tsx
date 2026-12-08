/** "−  n  +". */
export function Stepper(props: {
  label: string;
  value: string;
  fewer: { label: string; off: boolean };
  more: { label: string; off: boolean };
  onStep: (by: -1 | 1) => void;
}) {
  const button = "fr ib text-lg max-md:!size-11";
  return (
    <fieldset class="flex items-center gap-1 max-md:gap-0.5" aria-label={props.label}>
      <button
        type="button"
        class={[button, { "is-off": props.fewer.off }]}
        aria-label={props.fewer.label}
        disabled={props.fewer.off}
        onClick={() => props.onStep(-1)}
      >
        −
      </button>
      <output class="num w-9 text-center">{props.value}</output>
      <button
        type="button"
        class={[button, { "is-off": props.more.off }]}
        aria-label={props.more.label}
        disabled={props.more.off}
        onClick={() => props.onStep(1)}
      >
        +
      </button>
    </fieldset>
  );
}
