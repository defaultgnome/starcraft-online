import type { EngagementScale, Faction } from "../../gen/api";

export const faction_labels: Record<Faction, string> = {
  terran: "Terran",
  zerg: "Zerg",
  protoss: "Protoss",
};

export const scale_labels: Record<EngagementScale, string> = {
  skirmish: "Skirmish",
  standard: "Standard",
};
