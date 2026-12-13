// Builders for the play tests.
import type { ChoiceKind, Decision, DecisionUnitTurnStage, DraftKind } from "../../gen/engine";

export const activation = (player = 0): Decision => ({ activation: { player } });

export const unitTurn = (player = 0, stage: DecisionUnitTurnStage = "after_action"): Decision => ({
  unit_turn: { player, unit: 1, stage },
});

export const reactionWindow = (player = 0): Decision => ({
  reaction_window: { player, trigger: { unspecified: {} } },
});

export const choice = (kind: ChoiceKind, option_default = 0, player = 0): Decision => ({
  choice: { player, option_count: 2, option_default, kind, unit: null, marker: null },
});

export const draftPick = (
  kind: DraftKind,
  options: number[],
  owners: number[] = options.map(() => 0),
): Decision => ({
  draft_pick: { player: 0, option_count: options.length, kind, options, owners },
});

export const casualties = (
  player: number,
  unit: number,
  models_default: number[],
  removable_max: number,
): Decision => ({
  casualties: { player, unit, removable_max, default: models_default, eligible: 2 ** 32 - 1 },
});

export const abilityInput = (player = 0): Decision =>
  ({ ability_input: { player, kind: "generic" } }) as Decision;

export const displacement = (player = 0): Decision => ({
  displacement: { player, unit: 1, leader: 0, thing: { token: 9 } },
});
