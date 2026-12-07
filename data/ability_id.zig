//! Every special ability a card can name. Content refers to abilities by these ids, so a ZON
//! file naming an ability that does not exist fails to compile. The engine implements each id
//! in `engine/src/abilities/` and fails to compile if one is missing.

pub const AbilityId = enum {
    stimpack,
    concussive_shells,
};
