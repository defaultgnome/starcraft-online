// The ways to Deploy, as chips: asked only where there is more than one.
import type { ContentData } from "../../gen/data";
import type { DeployVia, DeployWay, GameView } from "../../gen/engine";
import { unitName } from "../unit-name";
import { ownerName, textOf } from "./ability-info";
import type { Menu } from "./menu";

export interface DeployMenuInput {
  content: ContentData;
  view: GameView;
  seat: number;
  ways: DeployWay[];
  chosen: DeployVia | null;
  choose: (via: DeployVia) => void;
}

export function deployMenu(input: DeployMenuInput): Menu {
  const { ways, chosen } = input;
  const entries = ways.map((way) => ({
    label: wayWords(input, way),
    selected: JSON.stringify(way.via) === JSON.stringify(chosen),
    choose: () => input.choose(way.via),
    fires: false as const,
  }));
  const note = chosen === null ? "Choose how to Deploy." : "Tap where the Leading Model goes.";
  return { rows: [entries], note };
}

/** "Deploy using Burrow Ambush from Zagara", "Deploy using Armed and Ready (Barracks)". */
function wayWords({ content, view, seat }: DeployMenuInput, { via, ability }: DeployWay): string {
  if ("entry_edge" in via || ability === null) return "Deploy from your Entry Edge";
  const { enabler } = enabled(via);
  const name = textOf(content, view, seat, enabler, ability)?.name ?? ability;
  const card = "card" in enabler ? ` (${ownerName(content, view, seat, enabler)})` : "";
  const through = throughOf(via);
  const from = through === null ? "" : ` from ${unitName(content, view, through)}`;
  return `Deploy using ${name}${card}${from}`;
}

function enabled(via: Exclude<DeployVia, { entry_edge: unknown }>) {
  if ("table_edge" in via) return via.table_edge;
  if ("place_from" in via) return via.place_from;
  if ("entry_unit" in via) return via.entry_unit;
  if ("place_from_entry_edge" in via) return via.place_from_entry_edge;
  // The engine lists no Faction Indicator: its arrival is an ability's own input.
  throw new Error("A Faction Indicator is no way to Deploy.");
}

function throughOf(via: DeployVia): number | null {
  if ("place_from" in via) return via.place_from.unit;
  return "entry_unit" in via ? via.entry_unit.unit : null;
}
