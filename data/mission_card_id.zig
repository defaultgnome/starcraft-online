//! One id per Mission Card; `data.mission_cards` is in this order. A Skirmish card that shares
//! its name with a Standard one has the `_skirmish` suffix.

pub const MissionCardId = enum {
    artefact_hunt,
    divide_and_conquer,
    supply_drop,
    fire_in_the_sky,
    frontlines,
    gather_the_resources,
    hold_position,
    artefact_hunt_skirmish,
    divide_and_conquer_skirmish,
    supply_drop_skirmish,
    fire_in_the_sky_skirmish,
    frontlines_skirmish,
    gather_the_resources_skirmish,
    hold_position_skirmish,
    media_blitz,
    media_blitz_skirmish,
};
