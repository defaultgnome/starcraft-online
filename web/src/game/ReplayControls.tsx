// The replay's controls, floating over the board's bottom edge like the play buttons.
import { For } from "solid-js";
import { Button } from "../ui/Button";
import { ChipGroup } from "../ui/ChipGroup";
import { IconButton } from "../ui/IconButton";

const speeds = [
  { value: "0.5", label: "½×" },
  { value: "1", label: "1×" },
  { value: "2", label: "2×" },
  { value: "4", label: "4×" },
];

export function ReplayControls(props: {
  /** Actions shown, 0 (the start) to `length`. */
  position: number;
  length: number;
  round: number;
  rounds: { round: number; position: number }[];
  playing: boolean;
  speed: string;
  onSpeed(speed: string): void;
  onForward(): void;
  onJump(position: number): void;
  onPlayPause(): void;
}) {
  /** The jump entry the shown position falls under. */
  const current = () => props.rounds.filter((start) => start.position <= props.position).at(-1);
  return (
    <div
      class={[
        "panel absolute bottom-3 left-1/2 z-10 -translate-x-1/2",
        "flex w-max max-w-[calc(100%-1rem)] flex-wrap items-center justify-center gap-2",
        "px-3 py-1.5 text-sm",
      ]}
    >
      <IconButton
        icon="chevron-left"
        label="Back one action"
        disabled={props.position === 0}
        onClick={() => props.onJump(props.position - 1)}
      />
      <Button size="small" disabled={props.length === 0} onClick={() => props.onPlayPause()}>
        {props.playing ? "Pause" : "Play"}
      </Button>
      <IconButton
        icon="chevron-right"
        label="Forward one action"
        disabled={props.position >= props.length}
        onClick={() => props.onForward()}
      />
      <select
        class="inp t0 text-sm max-md:!h-11"
        aria-label="Jump to round"
        onChange={(event) => props.onJump(Number(event.currentTarget.value))}
      >
        <option value="0" selected={current() === undefined}>
          Start
        </option>
        <For each={props.rounds}>
          {(start) => (
            <option value={start.position} selected={start.position === current()?.position}>
              Round {start.round}
            </option>
          )}
        </For>
      </select>
      <ChipGroup
        layout="compact"
        label="Speed"
        options={speeds}
        value={props.speed}
        onChange={(speed) => props.onSpeed(speed)}
      />
      <p role="status" class="tl whitespace-nowrap">
        Action {props.position} / {props.length} · Round {props.round}
      </p>
    </div>
  );
}
