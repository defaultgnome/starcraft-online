# StarCraft TMG Online

A web app where two players build army lists and play *StarCraft: Tabletop Miniature Game*,
with one rules engine (Zig, native and wasm) enforcing the rules. Game-rules terms keep the
rulebook's spelling and capitals; code names that differ are noted per entry.

## Language

### Game rules

**Unit**:
A group of Models that activates, moves and fights together. Built from one Unit Card.
_Avoid_: squad, group, army piece

**Model**:
One miniature in a Unit, standing on a Base. Zig: `Model`.
_Avoid_: figure, miniature, soldier

**Base**:
The footprint a Model stands on: round, an oval (Hydralisk, R-193) or a cross (Raven, R-194). The
card's `base_diameter_mm` is the diameter of a round Base and the length of the others, whose
`base_shape` gives the width. A non-round Base is a union of one or two capsules (a stadium and
two crossed pills). Zig: `Base`.
_Avoid_: footprint, token

**Unit Card**:
The printed card giving a Unit's characteristics, weapons and abilities. Zig: `UnitProfile`,
one ZON file each, id `UnitProfileId`.
_Avoid_: unit stats, unit definition

**Wave**:
The release a card came out in (1, 2, 3, …). Zig: `wave`.
_Avoid_: set, expansion

**Composition Option**:
A model count and its Mineral cost that a Unit may be fielded at; the army picks exactly one.
Zig: `Composition`, `UnitProfile.composition`.
_Avoid_: unit size, squad size

**Upgrade**:
An optional purchase on the reverse of a Unit Card that adds or replaces (⇄ FOR) a Weapon or
grants an ability. Costs one price per Composition Option. Zig: `Upgrade`, id `UpgradeId`.
_Avoid_: wargear, option

**Specialist**:
An Upgrade only one nominated Model carries. Zig: `Upgrade.specialist`.
_Avoid_: special weapon

**Loadout**:
What a Unit's Models carry once its Upgrades are applied: weapons, which Models have each, Hit
Points and any fixed Pool Supply (the Supply Value counted against the Supply Pool, R-086). Zig:
`Loadout`.
_Avoid_: equipment, kit

**Spotter**:
A friendly Unit another Unit's attack measures range and Line of Sight from (Coordinated Strike).
Zig: `RangeOrigin.Spotter`.
_Avoid_: observer

**Variant**:
A Unit Card that is a named version of another Unit (Raynor's Raider of Marine) and counts as
that Unit where a card names it. Zig: `UnitProfile.variant_of`.
_Avoid_: subtype

**Faction**:
Terran, Zerg or Protoss. A Subfaction (e.g. Terran Armed Forces) is a card-level variant.
_Avoid_: race (the rulebook uses "Race and Faction" only for army building), side

**Faction Card**:
The army's Subfaction card: starting Army Slots, a resource and Faction abilities. Units and
cards may require one. Zig: `FactionCard`, id `FactionCardId`.
_Avoid_: army card, subfaction card

**Tactical Card**:
A card bought with Vespene Gas that opens Army Slots and gives abilities and a resource.
Zig: `TacticalCard`, id `TacticalCardId`.
_Avoid_: building card, tech card

**Creep Card**:
A Zerg card bought with Vespene Gas that sets the Creep rules for the game. Zig: `CreepCard`.
_Avoid_: creep upgrade

**Virus Card**:
A Zerg card bought with Vespene Gas that Stukov's Forces adds to the list (its INFESTATION
ability asks for exactly one), as Zerg Creep asks for a Creep Card. Zig: `VirusCard`, `virus_card`.
_Avoid_: infestation card, disease card

**Resource (CP / BM / PE)**:
What a Faction pays ability costs with: Terran CP, Zerg BM, Protoss PE. Exhausting a Faction or
Tactical Card gives it. Zig: `resource`, `AbilityText.Cost`.
_Avoid_: mana, energy

**Army Slot**:
The category a Unit fills in an army: core, elite, support, air, hero. Zig: `ArmySlot`.
_Avoid_: unit type, role

**Combat Tag**:
A type tag on a Unit (Armoured, Biological, Light, Mechanical, Psionic, Flying, Ground, Infested) that
Surge and targeting rules read. Zig: `CombatTag`.
_Avoid_: unit class, trait

**Infested**:
The Combat Tag of Stukov's Units; ASHES OF THE UED also gives it to the Terran Units that
Stukov's Forces admits. Not the INFESTATION Status. Zig: `CombatTag.infested`.
_Avoid_: infestation (that is the Status)

**Speed**:
Inches a Unit may move; a split value (4"/7") switches to the second once one Model remains.
Zig: `speed_inches`, `speed_alone_inches`; `null` means the Unit cannot move.
_Avoid_: movement, move rate

**Armour**:
Target number on a D6 for the Armour Roll; 4 means 4+. Always 2 to 6.
_Avoid_: defence, save

**Evade**:
Target number for the Evade Roll, made against the Damage Pool; `null` means none.
_Avoid_: dodge (Dodge(X) is a separate keyword)

**Hit Points (HP)**:
Damage a Model can take before it is removed. Zig: `hit_points`.
_Avoid_: health, wounds

**Shield**:
Value added to the first Model's HP; lost under the FAQ conditions (SHIELDED Status).
_Avoid_: barrier

**Damage**:
What removes Models. A Unit carries it as one pool, its Total Damage (the Damage Marker). Zig:
`Unit.damage`, events `damage_added` and `damage_removed`. `damage_dealt` says what a Unit just
received, after every modifier, whether or not it stays on the marker.
_Avoid_: wound (only in the unused `wound_applied` event), harm

**Weapon**:
One attack profile on a Unit Card: Phase, Range, Rate of Attack, Hit, Surge, Damage, keywords.
_Avoid_: attack profile, gun

**Rate of Attack (RoA)**:
Dice rolled to hit per Model with the Weapon. Zig: `rate_of_attack`.
_Avoid_: shots, attacks count

**Surge**:
A Weapon's Surge Dice (D3 or D6) moving successful hits straight to the Damage Pool against
Units with the Surge Combat Tag. Zig: `surge_tags`, `surge_dice`.
_Avoid_: crit, bonus hits

**Batch**:
The attacks of one Weapon Profile resolved together, possibly split into pools against several
Units in close combat. Zig: one `AttackSpec`.
_Avoid_: volley, salvo

**Armour Pool**:
Successful hits waiting for the Armour Roll. Surge and CRITICAL HIT move dice out of it past
the roll.
_Avoid_: hit pool, save pool

**Damage Pool**:
Dice that will deal Damage after Armour and Evade Rolls. Evade is rolled against it.
_Avoid_: wound pool

**Keyword**:
A reusable rule word on a Weapon or ability (PIERCE, IMPACT, PRECISION, HIDDEN).
Zig: `WeaponKeyword`.
_Avoid_: tag (that is a Combat Tag), perk

**Special Ability**:
An Active, Passive or Reaction ability on a card. Behaviour is code; the card names it and prints
its text. Zig: `AbilityId`, printed as `AbilityText`.
_Avoid_: skill, power, spell

**Reaction**:
A Special Ability used in response to a trigger, at most one per player per Activation, or per
Phase outside one (R-076); Concussive Shells is the Marauder's. Zig: `Decision.reaction_window`, `Command.react`.
_Avoid_: interrupt, counter

**Round**:
One of up to 5 turns of four Phases. Zig: `round_count_max`.
_Avoid_: turn

**Phase**:
Movement, Assault, Combat or Scoring (and Cleanup). Zig: `Phase` (`.scoring` covers both).
_Avoid_: step, stage

**Activation**:
A Unit's single turn in a Phase, alternating between players; ends with an Action or a Pass.
Zig: `Decision.activation`.
_Avoid_: turn, go

**Action**:
What an activated Unit does: Deploy, Move, Disengage, Hold, Run, Ranged Attack, Charge, Close
Combat Attack (Close Ranks is part of it) and the Mission's Sabotage and Gather. Zig:
`ActionKind`; a Charge takes two Commands (`declare_charge`, `charge_move`). An ability used
"instead of performing an action" is the Unit's Action too (R-101): `ActionKind.ability`, which
`legalActions` never lists.
_Avoid_: order, move (Move is one specific Action)

**Initiative**:
Who is the First Player for a Phase; the First Player Marker records it.
_Avoid_: priority (the rulebook's Priority is casualty removal order)

**Reserves**:
Where a Unit waits, undeployed, until a Deploy Action. Zig: `Unit.deployed == false`.
_Avoid_: bench, hand

**Engaged / Engagement Range**:
A Unit within Engagement Range of an enemy is Engaged and may only target what it is engaged
with. "E" on a card.
_Avoid_: in melee, locked

**Facing**:
Which way a Model's Base points, in 64 steps of 5.6 degrees. Only an oval or cross Base has one
that matters. The player sets it where a Model ends a move or is set (R-192). Zig: `Facing`.
_Avoid_: rotation, heading

**Blast Template**:
The 5" circle a Blast weapon or ability sets over a target Model's Base; every Model it touches
is covered (R-178). Zig: `attack/template.zig`.
_Avoid_: area, splash

**Flamer Template**:
The 8" trapezoid, 1" wide at the attacker's base and 3" wide at its far end, a Firebat's Model
attacks with in place of its Rate of Attack: a die for each Model under it (R-208, R-209). Zig:
`attack/template.zig`.
_Avoid_: cone, flame

**Fire Wall**:
The 28mm token Incinerator Gauntlets set; a Unit that ends or crosses a move near it burns and the
token is removed (R-204, R-205). Zig: `abilities/fire_wall.zig`.
_Avoid_: flame wall

**Leading Model**:
The one Model that measures and moves; all others are set in Coherency.
_Avoid_: lead model, leader

**Coherency**:
The rule that every Model links to the Unit within a set distance, checked at the end of a
movement. Zig and UI call the helper "auto-coherency".
_Avoid_: formation, cohesion

**Follower**:
A Model of a Unit other than the Leading Model, set (not moved) after it. Zig: `placeFollowers`.
_Avoid_: trailing model, escort

**Base-to-Base contact**:
Two Bases touching, with a gap of at most 0.02" (R-024). A Charge and Close Ranks set Models in it
where they can. Zig: `inBaseContact`.
_Avoid_: touching, b2b

**Close Ranks**:
The 3" move of the Leading Model, ending closer to the enemy, made before a Close Combat Attack
(rules 8.8.1). The UI offers it as its own petal in the Combat Phase; the Command is the attack
with `close_ranks` filled.
_Avoid_: pile in

**Pinned**:
A Model already in Base-to-Base contact when Close Ranks starts, which is not moved. Zig:
`CloseRanks.pinned`.
_Avoid_: locked, stuck

**Coherency Link**:
A chain of straight lines, Model to Model within a Unit, joining a Model to the Leading Model;
terrain, other Units' Models and gaps the Leading Model could not pass break it. Zig:
`linkClear`.
_Avoid_: tether, chain

**Line of Sight (LoS)**:
Whether a Model can see another; the trace may be blocked by terrain. Sampled, not exact
(ADR-0009).
_Avoid_: visibility (the engine's `visible` query returns LoS)

**Full Cover**:
Terrain at least as tall (Effective Size) as both Models blocks Line of Sight through it. A
Flying Model never has it.
_Avoid_: total cover, hard cover

**Direct Cover**:
Terrain within 1" of a Model and at least as tall as that Model blocks Line of Sight through it,
whatever the other Model's height.
_Avoid_: partial cover, soft cover

**Close Quarters**:
Two Models within 3" of each other, base edge to base edge. It removes the Dead Zone, and Direct
Cover from terrain both are within 1" of; Full Cover stays.
_Avoid_: point blank, melee range

**Dead Zone**:
A Model on HIGH GROUND and one at GROUND LEVEL within 1" of the foot of that stack cannot see
each other beyond Close Quarters. Zig: `inDeadZone`.
_Avoid_: blind spot

**Effective Size**:
A terrain piece's Size plus the Size of any piece it is stacked on.
_Avoid_: height

**Elevation (GROUND LEVEL / MID / HIGH GROUND)**:
The level a Model stands at, derived from its position. Zig: `Elevation`, `standing`.
_Avoid_: altitude, floor

**Access Point**:
A stretch of a ramp's edge where elevation changes; along a platform's edge it leads onto the
platform. Zig: `Terrain.access_points`.
_Avoid_: door, entrance

**Gap Clearance**:
The narrowest space a Model may move through, set by its Size; it does not limit where a Model
stops. Zig: `gap_clearance_small`, `gap_clearance_large`.
_Avoid_: gap width, squeeze

**Movement Rules**:
What a Unit's abilities change about its moves: its own Gap Clearance and the terrain it crushes
(Large), terrain it passes and Access Points it ignores (Raptor Strain), other Units' bases it
passes and BURROWED kept (Tunneling Claws). Zig: `Question.movement_rules`, `followers.Rules`.
_Avoid_: move modifiers, movement keywords

**Horizontal Coherency**:
The distance of a Unit's Coherency: 3", or 4" with Squadron. Zig: `Question.coherency`,
`Mover.coherency_distance`.
_Avoid_: coherency range, spread

**Directly Towards / Directly Away**:
A move along the straight line through a target's Model, round what blocks it, the whole
distance (rules 4.5, R-123). Zig: `moveDirectly`.
_Avoid_: charge at, flee

**DISPLACEMENT**:
A keyword of a token and of a Unit with Gliding: a Leading Model may end a move overlapping it,
and the Leading Model's player then sets it in Base contact with that Model, or as close as it
fits (R-182, R-198). Zig:
`Token.displacement`, `Body.displacement`, `displacement.displace`.
_Avoid_: overlap, push

**Supply**:
A Unit's Current Supply Value, by its remaining Model count. Dropping it scores the enemy VP.
Zig: `SupplyBracket`. Its objective Supply is what it counts as to contest Mission Markers and
complete objectives, bonuses added before any floor; Zig: `supply.objectiveSupply`.
_Avoid_: points (Minerals are the army cost), pop

**Minerals**:
The army-building currency; a Unit's cost. Zig: `cost_minerals`.
_Avoid_: points, cost

**Vespene Gas**:
The second army-building currency, spent only on Tactical and Creep Cards. Zig: `cost_gas`.
_Avoid_: gas points

**Victory Points (VP)**:
Score from missions and from destroyed Supply. The higher total wins after Round 5.
_Avoid_: score, points

**Mission / Deployment Card**:
The objective ruleset and the starting-zone layout players agree in the Draft. Zig:
`MissionCard`, `DeploymentCard`.
_Avoid_: scenario, map (the map is the Battlefield)

**Control area**:
The ring 3" out from a Mission Marker's base: a Unit with a base inside it may Contest the Marker
(rules 8.9.1). The board draws it with the Zones of Influence. Zig:
`marker_control.contest_distance_hundredths`.
_Avoid_: capture zone, objective radius

**Mission Marker**:
An objective on the Battlefield whose control scores VP. It is Activated or Deactivated (two
sides of the marker); the Mission Card says which side each starts on. Standard Deployment
Cards place Markers 1 to 5, Skirmish cards only 1, 2 and 5. Zig:
`MissionCard.MissionMarkerState`.
_Avoid_: objective, flag

**Claim**:
A Unit taking a Controlled Mission Marker with it (Artefact Hunt), asked in the Scoring Phase.
Zig: `missions.Claim`, `ChoiceKind.claim_marker`.
_Avoid_: capture, pick up

**Carried Marker**:
A claimed Mission Marker, off the Battlefield with its carrier until the carrier must drop it.
Zig: `Unit.carrying_marker`, event `marker_carried`.
_Avoid_: held marker, artefact

**Supply Escalation**:
What the Supply Pool grows by at the start of each Round after the first, set by the Mission
Card with the Starting Supply. Zig: `supply_escalation`, `starting_supply`.
_Avoid_: supply per round, income

**Game Length**:
The Rounds a mission lasts, set by the Mission Card (usually 5). Zig: `game_length_rounds`.
_Avoid_: turn limit

**Instant Win**:
A Mission Card's Special Winning Condition that ends the game at once when a player leads by a
set number of VP. Zig: `MissionCard.instant_win_lead_vp`.
_Avoid_: sudden death, mercy rule

**Entry Edge**:
A stretch of table edge a Colour deploys from, set by the Deployment Card; its Zone of Influence
extends 6" in from it. Zig: `DeploymentCard.EntryEdge`.
_Avoid_: spawn, home edge

**Zone of Influence**:
The rectangle reaching in from an Entry Edge, as deep as the Deployment Card says. Zig:
`geometry.measure.Zone`.
_Avoid_: deployment zone, ZoI

**Colour (Red / Blue)**:
The side a player picks in the Draft. It sets their Entry Edges and Mission Marker affinity
(Markers 1 and 3 Red, 2 and 4 Blue, 5 Neutral); it is not the Seat. Zig: `PlayerColour`.
_Avoid_: team, side

**Engagement Scale**:
Game size, printed on Mission and Deployment Cards: Skirmish or Standard in v1 (Grand Offensive
is out of scope). Zig: `EngagementScale`. An Army List or Table may instead be Custom, with its
own limits; Custom is not an Engagement Scale.
_Avoid_: game size, mode

**Army List**:
A player's chosen Units, upgrades and cards, including 2 Mission and 2 Deployment Cards, checked for
legality. Lists are always open; only games from before that hide the undeployed roster ("Closed
Lists").
_Avoid_: roster (only for the hidden part), deck

**Violation**:
A broken army building rule in an Army List, with what to highlight. Zig: `lists.ListViolation`.
_Avoid_: error, Rejection (that refuses a Command)

**Table Settings**:
What a table checks Army Lists against: the Engagement Scale, or custom Mineral and Vespene Gas
limits.
Zig: `lists.TableSettings`.
_Avoid_: game options, rules settings

**Destroyed**:
A Unit whose last Model is removed; it never returns. Zig: `Unit.destroyed`.
_Avoid_: dead, killed

**Status**:
A named condition a Unit has or lacks: BURROWED, HIDDEN, SIEGE MODE, STATIONARY, SHIELDED,
INFESTATION. Zig: `Statuses`, `StatusKind`.
_Avoid_: state (that is the server's `State`), condition, flag

**Effect**:
A lasting change an ability leaves on a Unit, with its source and when it ends; the same source
replaces. Zig: `Effect`.
_Avoid_: modifier (one kind of Effect), aura (that is an ability's reach, below)

**Aura**:
A passive or Effect that changes Units other than its own while they are near. Zig:
`Ability.aura`.
_Avoid_: field, zone

**Detection**:
Taking HIDDEN from an enemy Unit while it is near a source, checked as Actions start and end,
as abilities end and at Round start. Zig: `Question.detection`, `statuses.revealDetected`.
_Avoid_: reveal (that shows a Reserves Unit)

**Token**:
A marker an ability sets on the Battlefield. Zig: `Token`, `Token.Kind`: Faction Indicator, Creep
Tumor, Shade, Corrosive Bile, Force Field, Force Wall, Dark Swarm, Psionic Storm, Bile Bomb and
Ravager Burrow.
_Avoid_: marker (that is a Mission Marker), counter

**Anchor**:
What the distance in an ability's text is measured from when it sets a Token: a Unit, one of its
Models, a Token or a stretch of table edge. Zig: `tokens.Anchor`.
_Avoid_: origin, reference point

**ON CREEP**:
A Ground Zerg Unit, of either player, within 6" of a Creep Tumor or a Source of Creep. Zig:
`Reader.onCreep`.
_Avoid_: creeped

**PLACE**:
Setting a Unit wholly within a distance of where it was, with no path; it is not a move.
_Avoid_: teleport, blink

**SUMMON / Summoned Unit**:
A Unit an ability brings into the game, not from the Army List; SUMMON also has it activate right
after its parent. Zig: `Unit.summoned_by` (the parent, or the Unit itself when it has none),
`abilities/summon.zig`. A Unit MORPH makes is new to the game too, but no Summoned Unit: it
scores as any other (`Unit.morphed`). Its Unit Card has `summoned` set and no Army Slot; no Army
List may take it.
_Avoid_: spawned unit

**Structure**:
A Unit whose card prints the Structure ability (D15): it is never Activated and performs no
actions, its Supply is 0, it never Controls or Contests a Mission Marker, and no ability may
target it unless the text says so. Attacks, IMPACT, HITS and area effects still reach it. Zig:
`Reader.isStructure`. A Biological Structure is another ability (R-111) and activates.
_Avoid_: building

**MORPH**:
Models of one Unit leaving play to become a new Unit of another Unit Card.
_Avoid_: transform (Mode Transformation changes a Status), evolve

**RESPAWN**:
Returning destroyed Models to their Unit.
_Avoid_: revive, heal (HEAL removes Damage)

**Discount**:
Something a player names to lower an ability's cost: a card, or a Model removed (Consume). Zig:
`Command.Discount`.
_Avoid_: rebate

**Arrival**:
A way of deploying other than from the player's Entry Edge, allowed by an ability. Zig:
`DeployVia` (which way), `abilities.Arrival` (one, as the allowing ability is asked about it with
`Ability.arrive`).
_Avoid_: deploy variant (in player-facing text), drop

**Attack Modifiers**:
What abilities change about one attack: a Reaction to the attack waiting on it, a passive
hearing its roll, or an Effect taking it over. Zig: `Ctx.attackModifiers`, `sequence.Modifiers`.
_Avoid_: attack buff

**Targeting Grant**:
A keyword a Reaction would give a weapon that changes what it may be aimed at. Zig:
`Question.targeting_grant`.
_Avoid_: preview keyword

**Borrowed Action**:
One action a Unit performs through another's ability without being activated (Khassar de
Templari). Zig: `activation.borrow`, `Ctx.borrowAction`.
_Avoid_: extra activation

**Forced Activation**:
The Unit that must be Activated next, before the opponent's turn: a Summoned Unit after its
parent, or a Unit an ability names (Bound by the Khala). Zig: `GameView.next_activation`,
`activation.forcedNext`. Executor's Will instead owes a player Activations in a row:
`GameView.activations_owed`.
_Avoid_: bonus activation

**Ability Input**:
The Decision in which an ability asks for targets or a position. Zig: `Decision.ability_input`,
`Command.ability_input`.
_Avoid_: prompt, Choice (that picks one numbered option)

**Trigger**:
A moment an ability may react to, such as a declared Charge. Zig: `Trigger`, `TriggerKind`.
_Avoid_: hook, event (that is an `Event`)

### Engine

**Engine**:
The pure Zig rules library: no I/O, clock or global RNG. Built native (server) and wasm
(browser).
_Avoid_: rules server, game logic

**Rules Version**:
A date-based label (e.g. 2026.12.0) covering engine code and data; a game finishes under the
one it started with. Zig: `RulesVersion` (`.v2026_12`).
_Avoid_: patch, edition, build number

**Content Data**:
ZON files for units, cards, missions, maps, typed by Zig structs. Zig: `ContentData`.
_Avoid_: config, database

**State**:
The full game, held only by the server.
_Avoid_: game, world

**GameView**:
Everything one player or a Spectator may see of a game; the browser holds it. Zig: `GameView`.
_Avoid_: client state, snapshot

**Spectator**:
Someone watching a game without a seat; in an old Closed Lists game both players' undeployed rosters are
hidden from them. Zig: a null `PlayerId`.
_Avoid_: observer

**Reach**:
Everywhere a Leading Model can end a move within a distance, measured along its shortest path
from where it starts, or from an Entry Edge for a Deploy. Zig: `geometry.reach.Reach`.
_Avoid_: range (that is a weapon's), movement area

**Battlefield**:
The board: a rectangle in 1/100 inch plus terrain. Zig `Battlefield`, so the generated TS does
not shadow JS `Map`; on the wire the `GameView` field is still `map`.
_Avoid_: map (in Zig names), board (UI word)

**Terrain**:
A convex polygon with a Size; stacked pieces add Effective Size. Zig: `geometry.Terrain`. The
convex parts of one physical piece share a `group`.
_Avoid_: scenery, obstacle

**Geometry Board / Body**:
What a geometry query looks at (the Battlefield, the terrain still present, every Model) and one
Model in it with its Statuses resolved. Zig: `geometry.Board`, `geometry.Body`.
_Avoid_: Board alone in player-facing text (UI word for the Battlefield)

**Command**:
What a player asks for; never names its player, the server attaches the sender. Zig: `Command`.
_Avoid_: action (that is a rules word), request, input

**Event**:
A small, concrete, append-only fact the engine emits and `apply` folds into a view.
Zig: `Event`.
_Avoid_: update, delta, message

**Decision stack**:
The stack of pending Decisions; the top names who acts next. Zig: `Decision`, `decision_stack_depth_max`,
`decision_stack.zig` (pairs each Decision with the Resolution waiting on it).
_Avoid_: turn state, queue

**Decision**:
One of activation, reaction_window, choice, draft_pick, unit_turn, charge_move, casualties,
ability_input.
_Avoid_: prompt, turn

**Resolution**:
A half-done sequence or ability waiting on a Decision; server only. Zig: `Resolution`,
`decision_stack.zig`.
_Avoid_: continuation, pending action

**Exec**:
The working copy one `step` changes, by emitting events. Zig: `Exec`.
_Avoid_: context, transaction

**Reader**:
How ability code and previews look at a GameView without changing it. Zig: `Reader`.
_Avoid_: query context

**Ctx**:
How ability code changes a game; each method emits events and keeps its meaning forever.
Zig: `Ctx`.
_Avoid_: ability API, context

**Use**:
One use of an Active Ability or Reaction: who, which ability, the acting Unit and the targets.
Zig: `Use`.
_Avoid_: activation (that is a Unit's turn), cast

**Occasion**:
A Trigger as it reaches one ability: whose it is and what happened. Zig: `Occasion`.
_Avoid_: event (that is an `Event`), notification

**Holder**:
Who is asked about a Characteristic: a passive's Unit or card, or the Unit carrying an Effect.
Zig: `Holder`.
_Avoid_: owner (that is `AbilityOwner`), subject

**Reaction Window**:
The Decision that lets a player use a Reaction or decline. Zig: `Decision.reaction_window`.
_Avoid_: interrupt, prompt

**Unit Turn**:
The Decision during a Unit's Activation: before, in or after its Action. Zig:
`Decision.unit_turn`.
_Avoid_: activation (that Decision picks the Unit)

**Charge Roll Distance**:
Speed plus the highest die of the Charge Roll (a D6, or more dice where an ability says "use the
higher") plus any bonus an ability adds (R-103): how far the Leading Model may go. Zig:
`Decision.ChargeMove.distance`, `Question.charge_roll`.
_Avoid_: charge range

**Frequency**:
How often a card lets an ability be used: once per Round (standard), once per Game or REPEATABLE.
Zig: `AbilityText.frequency`.

**Impact Dice**:
The dice IMPACT (X) Y makes after a successful Charge: X for each Model in the Fighting or
Supporting Rank, split by the charger between the declared targets that Model is in the ranks of,
each hitting on Y. Zig: `Command.ChargeMove.impact` (one entry per declared target),
`AttackSpec.Impact`, `abilities/impact.zig`.
_Avoid_: impact hits (those are the dice that passed)

**Nominated Model (Charge)**:
The Model of each Charge target the charger names for the engine's own Charge end to head for
(R-050). Zig: `Command.DeclareCharge.nominated`.
_Avoid_: preferred model

**Draft**:
The steps before Round 1 in which the players choose Colours, the Mission Card and the
Deployment Card from those each brought. Zig: `flow/draft.zig`, `GameView.Stage.draft`.
_Avoid_: setup (that is `Setup`, what a game starts from)

**Draft control**:
The Roll-Off winner's choice to pick either the Mission or the Deployment; the opponent picks the
other, and each removes two of the other's four cards first. Zig: `ChoiceKind.draft_control`.
_Avoid_: draft priority

**Roll-Off**:
Both players roll 2D6; the higher total wins and ties are rolled again. Zig: `dice.rollOff`.
_Avoid_: initiative roll (one use of it)

**Choice default**:
The option the engine names for a Choice: the UI pre-selects it, and a timeout takes it. The
Colour Choice pre-selects nothing, so its default applies only on timeout. Zig: `option_default`.
_Avoid_: suggestion

**Rejection**:
Why the engine refused a Command, with one human message. Zig: `Rejection`. The player-facing
form is a Failure.
_Avoid_: error

**Step / Apply / View**:
`step` validates a Command and rolls dice (server only); `apply` folds an Event in (pure,
shared); `view` redacts State for a player.
_Avoid_: update, reduce

**Legal actions**:
The Actions a Unit may take now; a read-only query shared by browser and server.
Zig: `legalActions`.
_Avoid_: valid moves

**Ruling**:
A house decision where the rules and FAQ are silent, recorded as R-001... in `RULINGS.md`.
_Avoid_: errata, house rule

**State hash**:
A hash of a player's view sent with events so the browser can detect a desync.
_Avoid_: checksum

**Seed**:
The per-game PRNG seed. It and the PRNG state never leave the server while the game is in progress; a finished game's export includes the seed, except for games resumed before saving was removed and the games they were resumed from, which share dice.
_Avoid_: random state

**Position (units)**:
All geometry is integer `i32` in 1/100 inch. Never floats in rules decisions.
_Avoid_: pixel, point (as a unit)

### Server & protocol

**Room**:
A live game in server memory, owning its state, command log and clock. Rebuilt from the
command log. Reached only through `RoomHost`.
_Avoid_: lobby, session, match

**Command log**:
Append-only `game_commands` rows; the source of truth for a game. Deleted a week after the game ends.
_Avoid_: save file, history

**Channel**:
A named WebSocket stream: `lobby`, `game:<id>`, `chat:<id>`.
_Avoid_: room (the in-memory game), topic

**Envelope**:
Every `/ws` message: `{ channel, seq, type, payload }`. Zig: `Envelope`.
_Avoid_: packet, frame

**Seq**:
A channel's message counter. `subscribe` carries `last_seq`, which the server ignores: it answers with a snapshot.
_Avoid_: version, sequence number

**Server message kinds**:
`view` (catch-up), `events`, `room`, `reject`, `presence` (not sent yet), and the notice
`refused`. Client kinds: `subscribe`, `command`, `review_ok`, `unsubscribe`. Zig: `ServerMessage`, `ClientMessage`.
_Avoid_: packet types

**Client id**:
A tab-chosen number on a command, echoed in `events.ack` or `reject.client_id`.
_Avoid_: request id

**Clock**:
Each player's chess clock, owned by the room; a player whose Clock runs out loses.
_Avoid_: timer

**Score review**:
Between Rounds, both players see the scoring; the game goes on when both press OK or after 30 s.
No Clock runs.
_Avoid_: pause (that is the clock pause at a server stop)

**Room entry**:
A command log row the room writes itself, with no user: flag, score review OK or end, clock pause or resume. Logs from before #86 also hold play-on, save and save withdrawal, which do nothing.
Zig: `RoomEntry`.
_Avoid_: system command

**Seat**:
A player's place at a table, 0 or 1. Zig: `PlayerId`.
_Avoid_: slot (that is Army Slot), side

### Product

**Table**:
A game being set up in the lobby; an Open Table is joinable and sets options.
_Avoid_: room, match, lobby game

**Guest**:
A player who has not registered: a short-lived account with a generated name, a
browser-session login and lists that go when it ends. No password.
_Avoid_: anonymous, temporary user

**Invite code**:
The code that lets a player join a private Table.

**Failure**:
What the player asked for and did not get, shown as one human message.
_Avoid_: error, exception

**Confirm**:
The explicit step after previewing an Action; nothing reaches the engine before it, and it
cannot be undone. The engine is final.
_Avoid_: submit, undo

**Staged Action**:
What a player has picked and previewed but not Confirmed. TS: `Staged`.
_Avoid_: intent, draft (the Draft is card selection)

**Draft**:
The rulebook's Mission and Deployment selection between players.
_Avoid_: vote

**Ladder**:
The ranking of players by their Ranked record; the Leaderboard page shows it.
_Avoid_: standings, league

**Ranked / Casual**:
Ranked games count for rating and achievements.
_Avoid_: competitive

**Replay**:
A finished game re-run from its commands and seed, shown with the current wasm `apply`; available for 7 days after the game ends.
_Avoid_: recording

**Builder Step**:
One of the army builder's four pages: Pre-game, Faction, Tactical, Units. TS: `Step`.
_Avoid_: tab, stage; not the engine's `step`

**List Issue**:
One thing wrong with an Army List, worded for the player and filed under a Builder Step. It never
stops a save. The engine's own finding is a violation. TS: `Issue`.
_Avoid_: error, warning

**Voice Line**:
The recorded clips a Unit may say for one action: select, move, attack or death. Unit Cards that
sound alike share one. TS: `VoiceLine`.
_Avoid_: bark, sound effect

## Open questions

- **Phase vs Scoring & Cleanup.** The rulebook's Phase 4 is "Scoring & Cleanup"; Zig `.scoring`
  covers both. Rename to `.scoring_cleanup`, or keep?
- **Unit vs Profile in code.** `Unit.profile` holds a `UnitProfileId` (a Unit Card). Settle
  whether to say "card" or "profile" in UI and TS.
- **Visibility.** The `visible` query means LoS, but FAQ and rules use "visible" for
  casualty removal. Same word, one meaning?
- **Seat vs Side.** `game_players.side` and `PlayerId` seat 0/1 name the same thing.
- **Supply cost words.** The rules call a Unit's army cost Minerals, but also "points"
  (12.10 Units and Upgrade Points). Use only Minerals?
- **Room vs Table.** A Table (lobby) becomes a Room (live game): confirm the hand-off word and
  who owns the settings.
