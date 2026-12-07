//! Rules 5.5, 5.6: the game scale a Mission or Deployment Card is designed for. Grand Offensive
//! is out of scope in v1.

pub const EngagementScale = enum { skirmish, standard };

/// Rules 9.1.4: the Vespene Gas limit is this share of the Mineral limit.
pub const gas_percent = 10;

/// Rules 9.1.1: the army's Mineral limit.
pub fn mineralsMax(scale: EngagementScale) u16 {
    return switch (scale) {
        .skirmish => 1000,
        .standard => 2000,
    };
}
