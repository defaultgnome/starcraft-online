import type { Faction } from "../gen/data";
import { dataErrorUrl } from "./data-error-report";

/** The "report a data error" link every unit card carries. */
export function DataErrorLink(props: { faction: Faction; unit_name: string }) {
  return (
    <a
      href={dataErrorUrl(props.faction, props.unit_name)}
      class="tl self-start text-[12px] underline max-md:py-3"
      target="_blank"
      rel="noreferrer"
    >
      Report a data error
      <span class="sr-only"> in {props.unit_name}</span>
    </a>
  );
}
