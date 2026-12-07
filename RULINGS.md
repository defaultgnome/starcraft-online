# Rulings

House decisions where the rules and FAQ are silent. Army list ids (LR-n) are temporary.

## LR-1: Rulebook 12.10 and 12.11 costs differ from the data

The data's costs are the rules version's costs; the rulebook value stays as a comment.

Test: `lists.zig`, "LR-1 upgrades are priced by Composition Option, from the data"

## LR-2: Units marked Unique

At most one Unit of that card in a list. Uniqueness is per card: a Variant is not
limited by the Unit it is a version of, and does not limit it.

Test: `lists.zig`, "LR-2 Unique unit may not repeat"

## LR-3: Two Units that exclude each other

The exclusion applies both ways and is reported once, on the later Unit.

Test: `lists.zig`, "LR-3 exclusive units are reported once, on the later one"

## LR-4: Two upgrades without SPECIALIST replacing the same weapon (Goliath)

Illegal together: after the first, no model carries the weapon the second replaces.

Test: `lists.zig`, "LR-4 two upgrades replacing the same weapon"

## LR-5: A SPECIALIST upgrade and one without replacing the same weapon

Illegal in either order. Several SPECIALIST upgrades may replace the same weapon, each
on its own model.

Test: `lists.zig`, "LR-5 Specialist replacing a weapon every model loses"

## LR-6: Upgrades that change Supply (Advanced Medic Facilities) and Army Slots

Army Slots use the Supply Profile at the chosen model count only.

Test: `lists.zig`, "LR-6 an upgrade that changes Supply keeps the Army Slots"

## LR-7: A Unit with a starting Supply Value of 0

It takes no Army Slot and needs no open slot of its type. No current card does this.

Test: none (no card to test with)

## LR-8: A list with no Units

Illegal: a game needs an army.

Test: `lists.zig`, "LR-8 a list needs a unit"

## LR-9: Vespene Gas limit under a custom Mineral limit

A tenth of the custom Mineral limit, rounded down.

Test: `lists.zig`, "LR-9 Vespene Gas limit is a tenth of the Mineral limit, rounded down"

## LR-10: Whether the Mission and Deployment Cards for the Draft are in the Army List

They are not; the table asks for them when the Draft is used.

Test: `lists.zig`, "a List parses from the JSON the web sends"

## LR-11: Who needs a Creep Card, and what it costs

A Faction Card with the Zerg Creep ability needs one and no other may take one. Its
cost counts against Vespene Gas.

Test: `lists.zig`, "LR-11 Creep Card: required by Zerg Creep, priced in Vespene Gas"

## LR-12: Repeating Tactical Cards that are not Unique

Allowed; each copy costs Vespene Gas and opens its slots.

Test: `lists.zig`, "LR-12 only Unique Tactical Cards may not repeat"

## LR-13: Totals of a list with illegal Units

A Unit of the wrong Faction or Faction Card, or a repeated or excluded one, still counts
toward Army Slots and Minerals. A Unit with an invalid model count counts nothing.

Test: `lists.zig`, "LR-13 invalid composition counts for nothing"

## LR-14: Waves

Every card in the rules version is allowed.

Test: `lists.zig`, "rulebook 9.1 Army Building Example is legal"

## LR-15: Editing a list after joining a table

The server validates again with the table's settings; the engine keeps no state.

Test: none (server behaviour)
