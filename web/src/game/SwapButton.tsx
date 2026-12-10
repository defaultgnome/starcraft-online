import { Button } from "../ui/Button";
import { Icon } from "../ui/Icon";
import type { SideTab } from "./SideContent";

/** Flips a side between its two views; shows the one on view and names the one it leads to. */
export function SwapButton(props: { tab: SideTab; player: string; onSwap(next: SideTab): void }) {
  const next = (): SideTab => (props.tab === "cards" ? "units" : "cards");
  const name = (tab: SideTab) => (tab === "units" ? "Units" : "Cards");
  return (
    <Button
      size="small"
      class="!h-11 min-w-42 gap-2.5"
      title={`Show ${name(next())}`}
      aria-label={`Show ${name(next())} for ${props.player} (now ${name(props.tab)})`}
      onClick={() => props.onSwap(next())}
    >
      <Icon name={props.tab === "units" ? "models" : "cards"} size={18} />
      {name(props.tab)}
      <span class="opacity-60" aria-hidden="true">
        ⇄ {name(next())}
      </span>
    </Button>
  );
}
