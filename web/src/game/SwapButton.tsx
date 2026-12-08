import { Button } from "../ui/Button";
import { Icon } from "../ui/Icon";
import type { SideTab } from "./SideContent";

/** Flips a side between its two views; labelled with the one it leads to. */
export function SwapButton(props: { tab: SideTab; player: string; onSwap(next: SideTab): void }) {
  const next = (): SideTab => (props.tab === "cards" ? "units" : "cards");
  return (
    <Button size="small" class="!h-11 min-w-42 gap-2.5" onClick={() => props.onSwap(next())}>
      <Icon name={next() === "units" ? "models" : "cards"} size={18} />
      {next() === "units" ? "Units" : "Cards"}
      <span class="sr-only"> for {props.player}</span>
    </Button>
  );
}
