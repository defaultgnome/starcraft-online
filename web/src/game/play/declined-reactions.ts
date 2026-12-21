// The targeting Reactions a player said no to when picking an attack: the Reaction Window that
// attack then opens does not ask them again.
import type { AbilityId, AbilityOwner, Command, Decision } from "../../gen/engine";
import type { Staged } from "./staged";

interface Sending {
  send: (command: Command) => number | null;
}

export type Declined = (top: Decision | null, owner: AbilityOwner, ability: AbilityId) => boolean;

// ponytail: kept for the attacking Unit until its next attack, and lost on a reload, when the
// window asks again. The command would have to carry them for the engine to know.
export function createDeclinedMemory() {
  let held: { unit: number; abilities: readonly AbilityId[] } | null = null;
  const declined: Declined = (top, owner, ability) => {
    if (top === null || !("reaction_window" in top) || held === null) return false;
    const { trigger } = top.reaction_window;
    if (!("attack_declared" in trigger) || trigger.attack_declared.unit !== held.unit) return false;
    return "unit" in owner && owner.unit === held.unit && held.abilities.includes(ability);
  };
  return {
    declined,
    /** `options` whose `send` remembers what the attack it sends was declined. */
    remembering<T extends Sending>(options: T, staged: () => Staged | null): T {
      const send = (command: Command) => {
        const sent = options.send(command);
        const attack = staged();
        if (sent === null || !("ranged_attack" in command || "close_combat_attack" in command)) {
          return sent;
        }
        if (attack?.kind === "ranged_attack" || attack?.kind === "close_combat_attack") {
          held = { unit: attack.unit, abilities: attack.declined ?? [] };
        }
        return sent;
      };
      return { ...options, send };
    },
  };
}
